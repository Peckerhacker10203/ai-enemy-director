"""A stand-in for the host of test_model_link: ready at once, and it chooses the last option of every question."""
import argparse
import json
import socket
import struct
import sys

options = argparse.ArgumentParser()
options.add_argument('--port', type=int)
options.add_argument('--data')
options.add_argument('--legacy-rcon-port', type=int)
options.add_argument('--legacy-rcon-password-file')
options = options.parse_args()
console = None


def say(text):
    print('2026-12-04T00:00:00Z', text, flush=True)


def frame(kind, text):
    body = struct.pack('<ii', 7, kind) + text.encode() + b'\0\0'
    return struct.pack('<i', len(body)) + body


with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as server:
    server.bind(('127.0.0.1', options.port))
    say('listening loopback')
    while True:
        packet, game = server.recvfrom(65536)
        packet = json.loads(packet)
        if packet['kind'] == 'bye':
            sys.exit(3)
        if packet['kind'] == 'hello':
            reply = dict(kind='ready')
        else:
            reply = dict(kind='choice', request=packet['request'], option=packet['options'][-1]['id'])
            say('decision metric session=s backend=cuda role=operation result=sent ms=20')
        if options.legacy_rcon_port:
            if not console:
                console = socket.create_connection(('127.0.0.1', options.legacy_rcon_port))
                with open(options.legacy_rcon_password_file, encoding='ascii') as key:
                    console.sendall(frame(3, key.read()))
                console.recv(4096)
            command = frame(2, '/enemy-director-input ' + json.dumps(reply))
            # In two pieces, as TCP may deliver it.
            console.sendall(command[:9])
            console.sendall(command[9:])
            console.recv(4096)
        else:
            server.sendto(json.dumps(reply).encode(), game)
