#!/usr/bin/env python3
"""Local Blink(1) bridge for Codex Desktop's read-only session state.

No network, transcript copies, Codex config edits, or hooks are required.
The SQLite/JSONL formats are internal Codex formats, so upgrades may need
an adapter update. Only state names and opaque turn IDs enter the log.
"""
import argparse
from contextlib import contextmanager
import datetime
import fcntl
import json
import logging
from logging.handlers import RotatingFileHandler
import os
from pathlib import Path
import re
import select
import signal
import sqlite3
import subprocess
import time

COLORS = {
    'working': '255,0,0', 'terminal': '160,0,255', 'testing': '0,0,255',
    'waiting': '255,180,0', 'question': '0,255,255',
    'attention': '255,90,0', 'finished': '0,255,0',
    'error': '255,0,0', 'off': '0,0,0',
}
PRIORITY = {'question': 8, 'waiting': 7, 'error': 6, 'testing': 5,
            'terminal': 4, 'attention': 3, 'working': 2}


def control_directory():
    return Path(os.environ.get('BLINK_CONTROL_DIR', str(Path.home() / 'Library/Application Support/CodexBlink')))


def call_state(name, arguments):
    """Classify available tool intent; approval is an indication, not a hook."""
    text = arguments if isinstance(arguments, str) else json.dumps(arguments)
    text = text[:262144]
    if 'request_user_input' in name or re.search(r'tools\.request_user_input(?:_async)?\s*\(', text):
        return 'question'
    if re.search(r'[\"\']?sandbox_permissions[\"\']?\s*:\s*[\"\']require_escalated', text):
        return 'waiting'
    shell = any(s in name for s in ('exec_command', 'write_stdin', 'shell', 'terminal'))
    shell = shell or bool(re.search(r'tools\.(?:exec_command|write_stdin)\s*\(', text))
    if shell:
        if re.search(r'\b(?:pytest|unittest|vitest|jest)\b|\b(?:npm|pnpm|yarn|cargo|go|bun)\s+(?:run\s+)?test\b', text):
            return 'testing'
        return 'terminal'
    if 'mcp' in name or re.search(r'tools\.(?:mcp__|web__|image_gen__)', text):
        return 'attention'
    return 'working'


class Turn:
    def __init__(self, turn_id, path, offset=0):
        self.turn_id, self.path = turn_id, Path(path)
        self.offset = offset or 0
        self.pending = {}
        self.question = False
        self.error_until = 0

    def consume(self, row):
        payload = row.get('payload', {})
        kind = payload.get('type')
        if row.get('type') == 'event_msg':
            if kind in ('task_started', 'user_message'):
                self.question = False
                self.pending.clear()
            if kind == 'item_completed':
                item = payload.get('item', {})
                if item.get('type') == 'UserMessage':
                    self.question = False
                if item.get('status') == 'failed' or item.get('exit_code', 0) not in (None, 0):
                    try:
                        stamp = datetime.datetime.fromisoformat(row['timestamp'].replace('Z', '+00:00')).timestamp()
                        remaining = 2 - max(0, time.time() - stamp)
                    except (KeyError, ValueError):
                        remaining = 0
                    if remaining > 0:
                        self.error_until = time.monotonic() + remaining
            return
        if row.get('type') != 'response_item':
            return
        if kind == 'message' and payload.get('role') == 'user':
            self.question = False
        if kind in ('custom_tool_call', 'function_call'):
            name = payload.get('name', '')
            args = payload.get('input', payload.get('arguments', ''))
            state = call_state(name, args)
            self.pending[payload.get('call_id', '')] = state
            if state == 'question':
                self.question = True
        elif kind in ('custom_tool_call_output', 'function_call_output'):
            self.pending.pop(payload.get('call_id', ''), None)

    def refresh(self):
        if self.path.stat().st_size == self.offset:
            return
        with self.path.open('rb') as f:
            if self.offset > os.fstat(f.fileno()).st_size:
                self.offset = 0
            f.seek(self.offset)
            while True:
                line = f.readline()
                if not line or not line.endswith(b'\n'):
                    break  # Retry an incomplete JSONL record on the next poll.
                self.offset = f.tell()
                try:
                    self.consume(json.loads(line))
                except (ValueError, TypeError, AttributeError):
                    continue

    def state(self):
        if self.question:
            return 'question'
        if self.error_until > time.monotonic():
            return 'error'
        return max(self.pending.values(), key=lambda s: PRIORITY[s], default='working')


class CodexState:
    def __init__(self, codex_home):
        self.home = Path(codex_home)
        self.turns = {}
        self.versions = None
        self.active = []
        self.latest = None
        self.db = sqlite3.connect((self.home / 'thread_history_1.sqlite').as_uri() + '?mode=ro', uri=True, timeout=1)
        self.db.execute('ATTACH DATABASE ? AS state', ((self.home / 'state_5.sqlite').as_uri() + '?mode=ro',))

    def current(self):
        # Guardian reviews and subagent turns must not finish the main chat's light.
        base = """FROM thread_turns h JOIN state.threads t ON t.id=h.thread_id
                  WHERE t.source NOT LIKE '%subagent%' AND t.archived=0"""
        versions = tuple(self.db.execute('PRAGMA ' + schema + '.data_version').fetchone()[0] for schema in ('main', 'state'))
        if versions != self.versions:
            active = self.db.execute('SELECT h.turn_id,t.rollout_path,h.rollout_byte_offset ' + base + " AND h.status='inProgress'").fetchall()
            latest = None if active else self.db.execute('SELECT h.status ' + base + ' ORDER BY h.started_at DESC,h.rollout_ordinal DESC LIMIT 1').fetchone()
            self.active, self.latest, self.versions = active, latest, versions
        active = self.active
        live = set()
        states = []
        for turn_id, path, offset in active:
            if not path:
                continue
            live.add(turn_id)
            turn = self.turns.get(turn_id)
            if turn is None:
                turn = self.turns[turn_id] = Turn(turn_id, path, offset)
            try:
                turn.refresh()
            except FileNotFoundError:
                pass
            states.append(turn.state())
        self.turns = {k: v for k, v in self.turns.items() if k in live}
        if states:
            return max(states, key=lambda s: PRIORITY[s]), len(active)
        latest = self.latest
        if latest is None:
            return 'off', 0
        return ('error' if latest[0] == 'failed' else 'finished'), 0


class PauseWake:
    def __init__(self, directory):
        self.queue = None
        self.descriptor = None
        if hasattr(select, 'kqueue'):
            try:
                directory.mkdir(parents=True, exist_ok=True)
                self.descriptor = os.open(directory, os.O_RDONLY)
                self.queue = select.kqueue()
                event = select.kevent(self.descriptor, filter=select.KQ_FILTER_VNODE,
                                     flags=select.KQ_EV_ADD | select.KQ_EV_CLEAR,
                                     fflags=select.KQ_NOTE_WRITE | select.KQ_NOTE_DELETE | select.KQ_NOTE_RENAME)
                self.queue.control([event], 0, 0)
            except OSError:
                self.close()

    def wait(self):
        if self.queue is None:
            time.sleep(1)
        else:
            # The timeout also lets SIGTERM finish promptly; no Codex or USB
            # scanning happens while this waits for manual-off to be removed.
            self.queue.control(None, 1, 1)

    def close(self):
        if self.queue is not None:
            self.queue.close()
            self.queue = None
        if self.descriptor is not None:
            os.close(self.descriptor)
            self.descriptor = None


class Bridge:
    def __init__(self, home, light, source_factory=CodexState):
        self.home, self.light, self.source_factory = home, light, source_factory
        self.source = None
        self.paused = False

    def close(self):
        if self.source is not None:
            self.source.db.close()
            self.source = None

    def poll(self):
        if self.light.paused.exists():
            self.close()
            if not self.paused:
                self.light.show('off')
            self.paused = True
            return 'off', None
        self.paused = False
        if self.source is None:
            self.source = self.source_factory(self.home)
        state, count = self.source.current()
        self.light.show(state)
        return state, count


class Light:
    def __init__(self, tool, serial):
        self.tool, self.serial = tool, serial
        self.control_dir = control_directory()
        self.paused = self.control_dir / 'manual-off'
        self.last_rgb = None
        self.sent_at = 0
        self.ready = False
        self.retry_at = 0

    def command(self, *args):
        device = ['--id', self.serial] if self.serial else []
        subprocess.run([self.tool, *device, '--quiet', *args],
                       check=True, stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL, timeout=3)

    @contextmanager
    def control_lock(self):
        self.control_dir.mkdir(parents=True, exist_ok=True)
        with (self.control_dir / 'control.lock').open('a') as lock:
            # Share this lock with blink-status: an in-flight RGB write must
            # finish before manual off, so it cannot relight the device later.
            fcntl.flock(lock, fcntl.LOCK_EX)
            yield

    def turn_off(self):
        with self.control_lock():
            self.paused.touch()
            self._show('off')

    def show(self, state):
        with self.control_lock():
            self._show('off' if self.paused.exists() else state)

    def _show(self, state):
        if time.monotonic() < self.retry_at:
            return
        rgb = COLORS[state]
        if state in ('attention', 'error') and int(time.monotonic() / 0.4) % 2:
            rgb = COLORS['off']
        try:
            if not self.ready:
                self.command('--servertickle', '0')
                self.command('--play', '0')
                self.ready = True
            # Refresh periodically so reconnecting the same USB device restores
            # the color even if the agent's state has not changed meanwhile.
            if rgb != self.last_rgb or time.monotonic() - self.sent_at >= 5:
                self.command('-m', '80', '--rgb', rgb)
                self.last_rgb = rgb
                self.sent_at = time.monotonic()
        except (OSError, subprocess.SubprocessError):
            logging.warning('USB unavailable; retrying in 10 seconds')
            self.retry_at = time.monotonic() + 10
            self.ready = False
            self.last_rgb = None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--codex-home', default=str(Path.home() / '.codex'))
    parser.add_argument('--tool', default='/opt/homebrew/bin/blink1-tool')
    parser.add_argument('--serial', default='', help='Device serial; defaults to the first Blink(1)')
    parser.add_argument('--status', action='store_true', help='Print detected state without touching USB')
    parser.add_argument('--state', choices=COLORS, help='Set a manual state; off persistently pauses automation')
    parser.add_argument('--log', default=str(Path.home() / 'Library/Logs/CodexBlink/service.log'))
    args = parser.parse_args()
    if args.status:
        state, active = CodexState(args.codex_home).current()
        paused = (control_directory() / 'manual-off').exists()
        print(json.dumps({'state': 'off' if paused else state, 'agent_state': state,
                          'manual_off': paused, 'active_chats': active}))
        return
    light = Light(args.tool, args.serial)
    if args.state:
        if args.state == 'off':
            light.turn_off()
        else:
            light.show(args.state)
        return
    Path(args.log).parent.mkdir(parents=True, exist_ok=True)
    logging.basicConfig(level=logging.INFO, format='%(asctime)s %(levelname)s %(message)s',
                        handlers=[RotatingFileHandler(args.log, maxBytes=1_000_000, backupCount=2)])
    running = True

    def stop(*_):
        nonlocal running
        running = False

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    previous = None
    bridge = Bridge(args.codex_home, light)
    wake = PauseWake(light.control_dir)
    last_error = 0
    logging.info('Bridge started; serial=%s', args.serial)
    while running:
        try:
            state, count = bridge.poll()
            if (state, count) != previous:
                logging.info('state=%s active_chats=%s', state, count)
                previous = (state, count)
        except (sqlite3.Error, OSError, ValueError) as exc:
            if time.monotonic() - last_error > 30:
                logging.error('Cannot read Codex state: %s', type(exc).__name__)
                last_error = time.monotonic()
            bridge.close()
        if bridge.paused:
            wake.wait()
        else:
            time.sleep(0.3)
    bridge.close()
    wake.close()
    if not bridge.paused:
        light.show('off')
    logging.info('Bridge stopped')


if __name__ == '__main__':
    main()
