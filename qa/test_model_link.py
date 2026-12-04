import json
import os
from pathlib import Path
import socket
import struct
import sys
import tempfile
import unittest
from unittest import mock

import model_link
from model_link import ModelLink

HOST = Path(__file__).with_name('fixtures')/'link_host.py'
# Both ends run on one computer here, so the game's end has a loopback address of its own.
GAME = '127.0.0.2'
GO, HOLD, OTHER = ({'id': f'wave:9:{choice}', 'label': ''} for choice in ('go:nauvis/1,2', 'hold', 'go:nauvis/3,4'))


def director(asked=0, answered=0, late=0, defaulted=0, **operation):
    """The status of the mod after a game. It has no counts of a role that was never asked."""
    counts = dict(asked=asked, answered=answered, late=late, defaulted=defaulted)
    return dict(questions={name: dict(wave=count) for name, count in counts.items()},
                **(dict(decision_counts=dict(operation=operation)) if operation else {}))


class Game:
    """The ports of a game: it asks by datagram and hears from them, or from its console where it has one."""
    def __init__(self, link):
        self.link, self.console = link, None
        self.udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.udp.bind((GAME, link.game_port))
        self.listener = socket.create_server((GAME, link.console_port)) if link.password else None

    def close(self):
        for opened in (self.udp, self.listener, self.console):
            if opened:
                opened.close()

    def ask(self, **packet):
        self.udp.sendto(json.dumps(packet).encode(), (GAME, self.link.settings['fed-host-port']))

    def hear(self, kind, seconds=10):
        """The next packet of the kind."""
        while (packet := self.command(seconds) if self.listener else self.datagram(seconds))['kind'] != kind:
            pass
        return packet

    def datagram(self, seconds):
        self.udp.settimeout(seconds)
        data, source = self.udp.recvfrom(65536)
        # The mod takes answers only from the port it asks.
        assert source == (GAME, self.link.settings['fed-host-port']), source
        return json.loads(data)

    def command(self, seconds):
        if not self.console:
            self.listener.settimeout(seconds)
            self.console, _ = self.listener.accept()
            self.console.settimeout(seconds)
            assert self.line() == self.link.password
        name, _, packet = self.line().partition(' ')
        assert name == '/enemy-director-input', name
        return json.loads(packet)

    def line(self):
        size, = struct.unpack('<i', self.read(4))
        body = self.read(size)
        self.console.sendall(struct.pack('<iii', 10, 7, 0) + b'\0\0')
        return body[8:-2].decode()

    def read(self, size):
        data = b''
        while len(data) < size:
            data += self.console.recv(size-len(data))
        return data

    def greet(self):
        """Say hello each second until the host listens, as the mod does."""
        for tick in range(60, 1200, 60):
            self.ask(kind='hello', tick=tick)
            try:
                return self.hear('ready', 1)
            except TimeoutError:
                pass
        raise TimeoutError('No host')


class LinkTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.log = Path(folder.name)/'host.log'

    def link(self, console=False, command=(sys.executable, str(HOST))):
        return ModelLink(list(command), console, self.log, python=sys.executable, script=model_link.__file__, address=GAME)

    def game(self, link):
        game = Game(link)
        self.addCleanup(game.close)
        game.greet()
        return game

    def test_questions_and_answers_pass_and_are_recorded(self):
        for console in (False, True):
            with self.subTest(console=console):
                with self.link(console) as link:
                    self.assertEqual('--rcon-password' in link.arguments, console)
                    self.assertFalse(set(link.settings.values()) & model_link.PLAYER_PORTS)
                    game = self.game(link)
                    for number, options in enumerate(([GO, HOLD], [GO, OTHER], [GO, OTHER, HOLD]), 1):
                        game.ask(kind='observe', request=f's:{number}', tick=100*number, options=options)
                        self.assertEqual(game.hear('choice'), dict(kind='choice', request=f's:{number}', option=options[-1]['id']))
                record = link.record(director(asked=3, answered=3, defaulted=9, round_trip_ticks=[4, 2, 3]))
                self.assertEqual((record['decided'], record['changed'], record['invalid']), (.25, 1, 0))
                self.assertEqual(record['answer_ticks'], dict(median=3, p95=4, last=[4, 2, 3]))
                # Without an answer the mod waits for a wave on its way, and else goes at its first target.
                self.assertEqual([(q['tick'], q['choice'], q['rule']) for q in record['questions']],
                                 [(100, HOLD['id'], HOLD['id']), (200, OTHER['id'], GO['id']), (300, HOLD['id'], HOLD['id'])])
                self.assertGreater(record['answer_ms']['median'], 0)
                self.assertEqual((record['host'], record['faults']), (dict(sent=3), []))
                self.assertEqual(record['ready']['tick'] % 60, 0)
                self.assertIn('listening', self.log.read_text())

    def test_answers_are_read_however_the_console_bytes_are_cut(self):
        def command(packet):
            body = struct.pack('<ii', 7, 2) + b'/enemy-director-input ' + json.dumps(packet).encode() + bytes(2)
            return struct.pack('<i', len(body)) + body
        for cut in (1, 5, 1000):
            link = self.link(console=True)
            for request in ('s:1', 's:2'):
                link.sent(dict(kind='observe', request=request, tick=5, options=[GO, OTHER]))
            stream = b''.join(command(dict(kind='choice', request=request, option=OTHER['id'])) for request in ('s:1', 's:2'))
            for start in range(0, len(stream), cut):
                link.read_console(stream[start:start+cut])
            self.assertEqual([question['choice'] for question in link.asked.values()], [OTHER['id']]*2)

    def test_the_ports_of_a_real_installation_are_never_taken(self):
        given = [mock.Mock(**{'getsockname.return_value': (GAME, port)}) for port in (61344, 61345, 50000)]
        with mock.patch.object(model_link.socket, 'socket', side_effect=given):
            self.assertIs(model_link.bound(socket.SOCK_DGRAM), given[2])
        self.assertTrue(given[0].close.called and given[1].close.called and not given[2].close.called)

    def test_percentiles_are_the_nearest_rank(self):
        self.assertEqual([model_link.percentile([4, 1, 3, 2], share) for share in (.5, .95, 0)], [2, 4, 1])

    def test_a_game_without_a_question(self):
        with self.link() as link:
            self.game(link)
        record = link.record(director(defaulted=2))
        self.assertEqual((record['asked'], record['decided'], record['answer_ticks']['median']), (0, 0, None))
        self.assertIsNone(link.record(director())['decided'])

    def test_what_goes_wrong_is_told(self):
        with self.link() as link:
            self.game(link)
        link.result['log'] += ('2026 d1 health=error\n2026 decision metric session=s role=operation result=invalid ms=3\n'
                               '2026 decision metric session=s role=operation result=unavailable ms=3\n')
        record = link.record(director(rejected_reply=4))
        self.assertEqual((record['invalid'], record['faults']), (6, ['2026 d1 health=error']))

    def test_a_game_whose_host_ended_or_never_was_ready_is_no_run(self):
        with self.link() as link:
            game = self.game(link)
            game.ask(kind='bye')
            # Nothing answers the next hello.
            with self.assertRaises(TimeoutError):
                game.ask(kind='hello', tick=1)
                game.hear('ready', 1)
        with self.assertRaisesRegex(RuntimeError, 'host exited 3 during the game'):
            link.record(director())
        with self.link() as link:
            pass
        with self.assertRaisesRegex(RuntimeError, 'never ready'):
            link.record(director())
        with self.assertRaisesRegex(RuntimeError, 'could not be started'):
            with self.link(command=['no-such-host']):
                pass

    def test_the_host_ends_with_the_game_also_when_this_side_is_gone(self):
        # The folder of the host goes too.
        self.enterContext(mock.patch.dict(os.environ, TMPDIR=str(self.log.parent)))
        for gone in (False, True):
            with self.subTest(gone=gone), self.link() as link:
                self.game(link)
                if gone:
                    link.process.stdin.close()
                    link.pipe.write = lambda *_: None
                    link.answers.join(30)
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as port:
                port.bind(('127.0.0.1', link.settings['fed-host-port']))
        self.assertEqual([path.name for path in self.log.parent.iterdir()], [self.log.name])
        link.result = None
        with self.assertRaisesRegex(RuntimeError, 'lost'):
            link.record(director())


if __name__ == '__main__':
    unittest.main()
