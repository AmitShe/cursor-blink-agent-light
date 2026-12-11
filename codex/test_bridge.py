import datetime
import json
from pathlib import Path
import sqlite3
import tempfile
import unittest

from codex_blink import CodexState, Turn, call_state
from install import install_progress, START, END


def response(kind, **kwargs):
    return {'type': 'response_item', 'payload': {'type': kind, **kwargs}}


class EventTests(unittest.TestCase):
    def test_pending_question_survives_async_return_until_user_reply(self):
        turn = Turn('turn', '/unused')
        turn.consume(response('function_call', name='functions.request_user_input_async', call_id='q'))
        turn.consume(response('function_call_output', call_id='q'))
        turn.consume(response('custom_tool_call', name='exec', input='tools.exec_command({cmd:"ls"})', call_id='s'))
        self.assertEqual(turn.state(), 'question')
        turn.consume(response('message', role='user'))
        self.assertEqual(turn.state(), 'terminal')
        turn.consume(response('custom_tool_call_output', call_id='s'))
        self.assertEqual(turn.state(), 'working')

    def test_concurrent_tools_complete_independently(self):
        turn = Turn('turn', '/unused')
        turn.consume(response('function_call', name='mcp__service__read', call_id='a'))
        turn.consume(response('function_call', name='exec_command', arguments={'cmd': 'npm test'}, call_id='b'))
        self.assertEqual(turn.state(), 'testing')
        turn.consume(response('function_call_output', call_id='a'))
        self.assertEqual(turn.state(), 'testing')
        turn.consume(response('function_call_output', call_id='b'))
        self.assertEqual(turn.state(), 'working')

    def test_partial_jsonl_is_retried(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / 'rollout.jsonl'
            row = json.dumps(response('function_call', name='request_user_input', call_id='q'))
            path.write_text(row[:25])
            turn = Turn('turn', path)
            turn.refresh()
            self.assertEqual(turn.offset, 0)
            with path.open('a') as f:
                f.write(row[25:] + '\n')
            turn.refresh()
            self.assertEqual(turn.state(), 'question')
            self.assertEqual(turn.offset, path.stat().st_size)

    def test_replaying_old_failure_does_not_show_error(self):
        turn = Turn('turn', '/unused')
        row = {'type': 'event_msg', 'timestamp': '2020-01-01T00:00:00Z',
               'payload': {'type': 'item_completed', 'item': {'type': 'CommandExecution', 'exit_code': 1}}}
        turn.consume(row)
        self.assertEqual(turn.state(), 'working')
        row['timestamp'] = datetime.datetime.now(datetime.timezone.utc).isoformat()
        turn.consume(row)
        self.assertEqual(turn.state(), 'error')

    def test_escalated_and_nested_calls(self):
        self.assertEqual(call_state('exec', 'tools.exec_command({cmd:"ls",sandbox_permissions:"require_escalated"})'), 'waiting')
        self.assertEqual(call_state('exec', 'await tools.mcp__service__read({})'), 'attention')


class ProgressInstallTests(unittest.TestCase):
    def test_preserves_existing_instructions_and_is_idempotent(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / 'AGENTS.md'
            original = '# My instructions\nKeep this intact.\n'
            path.write_text(original)
            snippet = START + '\nNew progress instructions\n' + END
            install_progress(path, snippet)
            first = path.read_text()
            self.assertTrue(first.startswith(original))
            self.assertIn(snippet, first)
            self.assertEqual(len(list(Path(folder).glob('*.bak'))), 1)
            install_progress(path, snippet)
            self.assertEqual(path.read_text(), first)
            self.assertEqual(len(list(Path(folder).glob('*.bak'))), 1)
            install_progress(path, snippet.replace('New progress', 'Updated progress'))
            self.assertEqual(path.read_text().count(START), 1)
            self.assertIn('Updated progress', path.read_text())

    def test_ambiguous_markers_leave_file_untouched(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / 'AGENTS.md'
            original = '# Existing rules\n' + START
            path.write_text(original)
            with self.assertRaises(ValueError):
                install_progress(path, START + '\nProgress\n' + END)
            self.assertEqual(path.read_text(), original)


class DatabaseTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.home = Path(self.folder.name)
        self.history = sqlite3.connect(self.home / 'thread_history_1.sqlite')
        self.history.execute('CREATE TABLE thread_turns (thread_id TEXT,turn_id TEXT,status TEXT,started_at INTEGER,rollout_ordinal INTEGER,rollout_byte_offset INTEGER)')
        self.state = sqlite3.connect(self.home / 'state_5.sqlite')
        self.state.execute('CREATE TABLE threads (id TEXT,rollout_path TEXT,source TEXT,archived INTEGER)')

    def tearDown(self):
        self.history.close()
        self.state.close()
        self.folder.cleanup()

    def add(self, ident, status, start, source='vscode', question=False):
        path = self.home / (ident + '.jsonl')
        path.write_text(json.dumps(response('function_call', name='request_user_input', call_id='q')) + '\n' if question else '')
        self.state.execute('INSERT INTO threads VALUES (?,?,?,0)', (ident, str(path), source))
        self.history.execute('INSERT INTO thread_turns VALUES (?,?,?,?,?,0)', (ident, ident, status, start, start))
        self.state.commit()
        self.history.commit()

    def test_guardian_completion_does_not_finish_active_parent(self):
        self.add('parent', 'inProgress', 1)
        self.add('guardian', 'completed', 2, '{"subagent":{"other":"guardian"}}')
        reader = CodexState(self.home)
        self.assertEqual(reader.current(), ('working', 1))
        self.history.execute("UPDATE thread_turns SET status='completed' WHERE thread_id='parent'")
        self.history.commit()
        self.assertEqual(reader.current(), ('finished', 0))
        reader.db.close()

    def test_attention_in_other_chat_takes_priority(self):
        self.add('one', 'inProgress', 1)
        self.add('two', 'inProgress', 2, question=True)
        reader = CodexState(self.home)
        self.assertEqual(reader.current(), ('question', 2))
        self.history.execute("UPDATE thread_turns SET status='completed' WHERE thread_id='two'")
        self.history.commit()
        self.assertEqual(reader.current(), ('working', 1))
        reader.db.close()

    def test_latest_failed_turn_is_visible(self):
        self.add('one', 'completed', 1)
        self.add('two', 'failed', 2)
        reader = CodexState(self.home)
        self.assertEqual(reader.current(), ('error', 0))
        reader.db.close()


if __name__ == '__main__':
    unittest.main()
