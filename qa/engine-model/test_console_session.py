import contextlib
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import MagicMock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import engine_model_run


class Stop(Exception):
    pass


class ConsoleSessionTests(unittest.TestCase):
    """The private engine console opens whenever the run needs it, on every engine series."""

    def opened_console(self, version, brain_profile=None, defer_profile=False):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            data = root / 'game/data'
            (data / 'base').mkdir(parents=True)
            (data / 'base/info.json').write_text(json.dumps({'version': version}), encoding='utf-8')
            (data / 'server-settings.example.json').write_text('{}', encoding='utf-8')
            exe = root / 'game/bin/x64/factorio.exe'
            exe.parent.mkdir(parents=True)
            exe.write_bytes(b'')
            archive = root / 'factorio-enemy-director_0.20.21.zip'
            archive.write_bytes(b'archive')
            host = root / 'host/EnemyDirector.Host.dll'
            host.parent.mkdir()
            host.write_bytes(b'host')
            folder = root / 'run'
            folder.mkdir()
            cfg = engine_model_run.stage(folder, archive, exe, brain_profile=brain_profile,
                                         defer_profile=defer_profile, ports=[40001, 40002])
            seen = {}

            @contextlib.contextmanager
            def game(*_, rcon_port=None, password=None, **__):
                seen.update(rcon_port=rcon_port, password=password)
                raise Stop()
                yield

            with patch.object(engine_model_run, 'game', game), \
                    patch.object(engine_model_run.subprocess, 'Popen', return_value=MagicMock()) as popen:
                with self.assertRaises(Stop):
                    engine_model_run.run(folder, cfg, root / 'bundle', 'CUDA0', host)
            seen['host_cmd'] = popen.call_args.args[0]
            return seen

    def test_a_deferred_profile_on_2_1_opens_the_console_without_legacy_replies(self):
        seen = self.opened_console('2.1.25', brain_profile='qa-planner', defer_profile=True)
        self.assertIsInstance(seen['rcon_port'], int)
        self.assertTrue(seen['password'])
        self.assertNotIn('--legacy-rcon-port', seen['host_cmd'])

    def test_2_1_without_a_console_need_opens_no_console(self):
        seen = self.opened_console('2.1.25')
        self.assertIsNone(seen['rcon_port'])
        self.assertIsNone(seen['password'])

    def test_2_0_replies_through_the_console(self):
        seen = self.opened_console('2.0.77')
        self.assertIsInstance(seen['rcon_port'], int)
        self.assertIn('--legacy-rcon-port', seen['host_cmd'])


if __name__ == '__main__':
    unittest.main()
