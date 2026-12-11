#!/usr/bin/env python3
"""Install the local bridge and a per-user macOS LaunchAgent."""
import argparse
import datetime
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import time

START = '<!-- codex-blink-progress:start -->'
END = '<!-- codex-blink-progress:end -->'


def install_progress(path, snippet):
    existing = path.read_text() if path.exists() else ''
    block = snippet.strip() + '\n'
    if START in existing or END in existing:
        if existing.count(START) != 1 or existing.count(END) != 1:
            raise ValueError('Ambiguous CodexBlink instruction markers; existing instructions were preserved')
        start, end = existing.index(START), existing.index(END) + len(END)
        if end < start:
            raise ValueError('Invalid CodexBlink instruction markers')
        updated = existing[:start] + block.rstrip('\n') + existing[end:]
    else:
        updated = existing + ('\n\n' if existing else '') + block
    if updated != existing:
        path.parent.mkdir(parents=True, exist_ok=True)
        if path.exists():
            stamp = datetime.datetime.now().strftime('%Y%m%d-%H%M%S-%f')
            shutil.copy2(path, path.with_name(path.name + '.' + stamp + '.bak'))
        path.write_text(updated)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--serial', default='', help='Device serial; defaults to the first Blink(1)')
    parser.add_argument('--tool', default='/opt/homebrew/bin/blink1-tool')
    parser.add_argument('--install-progress-instructions', action='store_true', help='Merge colored progress instructions into ~/.codex/AGENTS.md')
    args = parser.parse_args()
    source = Path(__file__).resolve().parent
    home = Path.home()
    target = home / 'Library/Application Support/CodexBlink'
    logs = home / 'Library/Logs/CodexBlink'
    agents = home / 'Library/LaunchAgents'
    label = 'com.amitsheffer.codex-blink'
    domain = 'gui/' + str(os.getuid())
    plist_path = agents / (label + '.plist')
    stamp = datetime.datetime.now().strftime('%Y%m%d-%H%M%S-%f')

    subprocess.run([args.tool, '--list'], check=True)
    status_source = source / 'bin/blink-status'
    if not status_source.exists():
        status_source = source.parent / 'bin/blink-status'
    if not status_source.is_file():
        raise FileNotFoundError(status_source)
    for directory in (target, logs, agents, home / 'bin'):
        directory.mkdir(parents=True, exist_ok=True)
    if args.install_progress_instructions:
        install_progress(home / '.codex/AGENTS.md', (source / 'progress-instructions.md').read_text())
    if plist_path.exists():
        shutil.copy2(plist_path, target / ('launchagent-' + stamp + '.bak'))
        subprocess.run(['/bin/launchctl', 'bootout', domain + '/' + label],
                       check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    for src, dest in [(source / 'codex_blink.py', target / 'codex_blink.py'),
                      (status_source, home / 'bin/blink-status')]:
        if dest.exists():
            shutil.copy2(dest, target / (dest.name + '-' + stamp + '.bak'))
        shutil.copy2(src, dest)
        dest.chmod(0o755)

    command = ['/usr/bin/python3', str(target / 'codex_blink.py'), '--tool', args.tool]
    if args.serial:
        command.extend(['--serial', args.serial])
    plist = {
        'Label': label,
        'ProgramArguments': command,
        'RunAtLoad': True,
        'KeepAlive': True,
        'ThrottleInterval': 10,
        'ProcessType': 'Background',
        'StandardOutPath': str(logs / 'launchd.out.log'),
        'StandardErrorPath': str(logs / 'launchd.err.log'),
        'EnvironmentVariables': {'PYTHONUNBUFFERED': '1'},
    }
    with plist_path.open('wb') as f:
        plistlib.dump(plist, f)
    plist_path.chmod(0o644)
    # launchd can briefly reject bootstrap while the previous process shuts down.
    for attempt in range(20):
        result = subprocess.run(['/bin/launchctl', 'bootstrap', domain, str(plist_path)],
                                capture_output=True, text=True)
        if result.returncode == 0:
            break
        if result.returncode != 5 or attempt == 19:
            raise RuntimeError(result.stderr.strip())
        time.sleep(0.3)
    subprocess.run(['/bin/launchctl', 'print', domain + '/' + label], check=True)
    print('Installed:', target)
    print('Manual CLI:', home / 'bin/blink-status')
    print('Log:', logs / 'service.log')

    if args.install_progress_instructions:
        print('Progress instructions:', home / '.codex/AGENTS.md')


if __name__ == '__main__':
    main()
