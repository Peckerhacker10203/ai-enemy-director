"""Join a headless game in WSL to its own host on Windows, and record what the model was asked and what it answered.

A game sends its questions to the loopback address, and the host listens only there, but WSL and Windows each have
their own. So ModelLink, in WSL, starts this file with the Python of Windows. That part starts the host and the two
pass on every datagram, and the console connection of a 2.0 game, through its standard input and output.
"""
from collections import Counter
import json
from math import ceil
from pathlib import Path
import re
import secrets
import socket
import struct
import subprocess
import sys
import tempfile
from threading import Lock, Thread
import time

LOOPBACK = '127.0.0.1'
# The ports of a real installation on this computer.
PLAYER_PORTS = {61344, 61345}
# The kinds of a frame: START and STOP carry JSON, CLOSED ends a console connection.
START, DATAGRAM, CONSOLE, CLOSED, STOP = b'h', b'u', b'c', b'x', b'q'
HEADER = struct.Struct('<cI')
# What the log of a host says when all goes well. Any other line is a fault.
USUAL = re.compile(r'\S+ (listening |active map opened|d1 ready |choice role=|decision metric |decision stages |no active maps)')


class Pipe:
    """Whole frames through a pair of byte streams, written by several threads."""
    def __init__(self, source, target):
        self.source, self.target, self.lock = source, target, Lock()

    def write(self, kind, data=b''):
        with self.lock:
            self.target.write(HEADER.pack(kind, len(data)) + data)
            self.target.flush()

    def read(self):
        """The next frame, or STOP when the other side is gone."""
        header = self.source.read(HEADER.size)
        if len(header) < HEADER.size:
            return STOP, b''
        kind, size = HEADER.unpack(header)
        return kind, self.source.read(size)


def bound(kind, address=LOOPBACK, port=0):
    while True:
        opened = socket.socket(socket.AF_INET, kind)
        opened.bind((address, port))
        if opened.getsockname()[1] not in PLAYER_PORTS:
            return opened
        opened.close()


def free_port(kind, address=LOOPBACK):
    with bound(kind, address) as taken:
        return taken.getsockname()[1]


class Console:
    """The one open console connection. Its bytes go out as frames, and its end as CLOSED."""
    def __init__(self, pipe):
        self.pipe, self.connection = pipe, None

    def open(self, connection):
        self.connection = connection
        Thread(target=self.pump, args=[connection], daemon=True).start()

    def pump(self, connection):
        try:
            while data := connection.recv(65536):
                self.pipe.write(CONSOLE, data)
        except OSError:
            pass
        connection.close()
        if self.connection is connection:
            self.connection = None
            self.pipe.write(CLOSED)

    def send(self, data):
        if connection := self.connection:
            try:
                connection.sendall(data)
            except OSError:
                self.close()

    def close(self):
        if connection := self.connection:
            self.connection = None
            connection.close()


def serve(pipe):
    """The part on Windows: run the host until the other side stops or is gone, then give its log back."""
    _, start = pipe.read()
    start = json.loads(start)
    console = Console(pipe)
    with tempfile.TemporaryDirectory(prefix='fed-host-', ignore_cleanup_errors=True) as folder, \
            bound(socket.SOCK_DGRAM) as game, bound(socket.SOCK_STREAM) as listener:
        folder = Path(folder)
        host_port, game_port = free_port(socket.SOCK_DGRAM), game.getsockname()[1]
        command = [*start['command'], '--port', str(host_port), '--data', str(folder/'data')]
        if start['password']:
            key = folder/'console.key'
            key.write_text(start['password'], encoding='ascii')
            listener.listen()
            command += ['--legacy-rcon-port', str(listener.getsockname()[1]), '--legacy-rcon-password-file', str(key)]

        def replies():
            while True:
                try:
                    pipe.write(DATAGRAM, game.recv(65536))
                except ConnectionResetError:
                    pass  # Windows reports here that the host did not listen yet.
                except OSError:
                    return

        def connections():
            while True:
                try:
                    console.open(listener.accept()[0])
                except OSError:
                    return

        host = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                creationflags=getattr(subprocess, 'CREATE_NO_WINDOW', 0))
        log = []
        reader = Thread(target=lambda: log.append(host.stdout.read()), daemon=True)
        reader.start()
        try:
            pipe.write(START, json.dumps(dict(host_port=host_port, game_port=game_port)).encode())
            Thread(target=replies, daemon=True).start()
            if start['password']:
                Thread(target=connections, daemon=True).start()
            while (frame := pipe.read())[0] != STOP:
                kind, data = frame
                if kind == DATAGRAM:
                    game.sendto(data, (LOOPBACK, host_port))
                elif kind == CONSOLE:
                    console.send(data)
                elif kind == CLOSED:
                    console.close()
            ended = host.poll()
        finally:
            if host.poll() is None:
                host.terminate()
            host.wait(20)
        # The model server of the host holds this output too, so its end is the end of both.
        reader.join(20)
        pipe.write(STOP, json.dumps(dict(ended=ended, log=b''.join(log).decode('utf-8', 'replace'))).encode())


def percentile(values, share):
    """Nearest rank, as the mod gives its own latency. None without values."""
    return sorted(values)[max(1, ceil(share*len(values)))-1] if values else None


class ModelLink:
    """The host of one game, from before the game starts until after it ended.

    command: the host and its options without its ports and its data folder, with paths of Windows.
    console: the game takes answers through its console, as 2.0 does.
    """
    def __init__(self, command, console, log, python='python.exe', script=None, address=LOOPBACK):
        self.command, self.log, self.address = command, log, address
        self.launch = [python, script or windows_path(__file__)]
        self.password = secrets.token_hex(24) if console else None
        self.asked, self.first_hello, self.last_tick, self.ready = {}, None, None, None
        self.commands, self.result = b'', None

    def __enter__(self):
        self.process = subprocess.Popen(self.launch, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.pipe = Pipe(self.process.stdout, self.process.stdin)
        try:
            self.pipe.write(START, json.dumps(dict(command=self.command, password=self.password)).encode())
            kind, ports = self.pipe.read()
            if kind != START:
                raise RuntimeError('The host could not be started on Windows')
            ports = json.loads(ports)
            self.game_port = ports['game_port']
            # The game takes answers only from the port it asks.
            self.questions = bound(socket.SOCK_DGRAM, self.address, ports['host_port'])
        except BaseException:
            self.process.kill()
            self.process.communicate()
            raise
        self.settings = {'fed-host-port': ports['host_port'], 'fed-game-port': self.game_port}
        self.arguments = ['--enable-lua-udp', str(self.game_port)]
        if self.password:
            self.console_port = free_port(socket.SOCK_STREAM, self.address)
            self.arguments += ['--rcon-bind', f'{self.address}:{self.console_port}', '--rcon-password', self.password]
        self.console = Console(self.pipe)
        Thread(target=self.outward, daemon=True).start()
        self.answers = Thread(target=self.inward, daemon=True)
        self.answers.start()
        return self

    def __exit__(self, *_):
        try:
            self.pipe.write(STOP)
            self.answers.join(60)
        except OSError:
            pass  # The other side is gone; the missing result says so.
        finally:
            self.questions.close()
            self.console.close()
            if not self.result:
                self.process.kill()
            self.process.communicate(timeout=20)
            self.log.write_text(self.result['log'] if self.result else 'No log came back from Windows.\n', encoding='utf-8')

    def outward(self):
        while True:
            try:
                data = self.questions.recv(65536)
                self.sent(json.loads(data))
                self.pipe.write(DATAGRAM, data)
            except OSError:
                return

    def inward(self):
        while (frame := self.pipe.read())[0] != STOP:
            kind, data = frame
            if kind == DATAGRAM:
                self.received(json.loads(data))
                self.questions.sendto(data, (self.address, self.game_port))
            elif kind == CONSOLE:
                self.read_console(data)
                if not self.console.connection:
                    try:
                        self.console.open(socket.create_connection((self.address, self.console_port)))
                    except OSError:
                        self.pipe.write(CLOSED)
                self.console.send(data)
            elif kind == CLOSED:
                self.console.close()
                self.commands = b''
        self.result = json.loads(frame[1]) if frame[1] else None

    def read_console(self, data):
        """The answers in the console commands, whose frames may come in pieces."""
        self.commands += data
        while len(self.commands) >= 4 and len(self.commands) >= 4 + (size := struct.unpack('<i', self.commands[:4])[0]):
            body, self.commands = self.commands[12:2+size], self.commands[4+size:]
            name, _, packet = body.partition(b' ')
            if name == b'/enemy-director-input':
                self.received(json.loads(packet))

    def sent(self, packet):
        now = time.perf_counter()
        if packet['kind'] == 'hello':
            self.first_hello, self.last_tick = self.first_hello or now, packet['tick']
        elif packet['kind'] == 'observe':
            self.asked.setdefault(packet['request'], dict(tick=packet['tick'], options=packet['options'], at=now))

    def received(self, packet):
        now = time.perf_counter()
        if packet['kind'] == 'ready' and not self.ready:
            self.ready = dict(tick=self.last_tick, seconds=round(now-self.first_hello, 1))
        elif packet['kind'] == 'choice' and 'ms' not in (question := self.asked[packet['request']]):
            question.update(choice=packet['option'], ms=round(1000*(now-question['at']), 1))

    def record(self, director):
        """What the model did in the game, from the counts of the mod and from what went through this link."""
        if not self.result:
            raise RuntimeError('The host on Windows was lost')
        if self.result['ended'] is not None:
            raise RuntimeError(f"The host exited {self.result['ended']} during the game")
        if not self.ready:
            raise RuntimeError('The model was never ready')
        counts = director.get('decision_counts', {})
        wave = {name: director['questions'][name]['wave'] for name in ('asked', 'answered', 'late', 'defaulted')}
        ticks = counts.get('operation', {}).get('round_trip_ticks', [])
        lines = self.result['log'].splitlines()
        hosts = Counter(re.findall(r'decision metric .*? result=(\S+)', self.result['log']))
        questions = [{key: value for key, value in question.items() if key != 'at'} for question in self.asked.values()]
        for question in questions:
            question['rule'] = rule(question['options'])
        times = [question['ms'] for question in questions if 'ms' in question]
        return dict(
            **wave,
            invalid=counts.get('operation', {}).get('rejected_reply', 0) + hosts['invalid'] + hosts['unavailable'],
            decided=wave['answered']/decisions if (decisions := wave['answered']+wave['defaulted']) else None,
            changed=sum('choice' in question and question['choice'] != question['rule'] for question in questions),
            # The mod keeps the last 32 of a game.
            answer_ticks=dict(median=percentile(ticks, .5), p95=percentile(ticks, .95), last=ticks),
            answer_ms=dict(median=percentile(times, .5), p95=percentile(times, .95)),
            ready=self.ready, host=dict(hosts), faults=[line for line in lines if not USUAL.match(line)], questions=questions)


def rule(options):
    """What the mod does without an answer: it waits for a wave that is on its way, else it goes at the first target."""
    names = [option['id'] for option in options]
    return next((name for name in names if name.endswith(':hold')), names[0])


def windows_path(path):
    return subprocess.run(['wslpath', '-w', str(path)], check=True, capture_output=True, text=True).stdout.strip()


if __name__ == '__main__':
    serve(Pipe(sys.stdin.buffer, sys.stdout.buffer))
