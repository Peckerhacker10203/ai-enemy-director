"""Exercise the Windows release host against a local Factorio RCON protocol fixture."""
import argparse
import json
from pathlib import Path
import secrets
import socket
import struct
import subprocess
import tempfile
import time


def read_frame(stream):
    raw=stream.read(4)
    assert len(raw)==4
    size,=struct.unpack("<i",raw)
    assert 10<=size<=4096
    body=stream.read(size)
    assert len(body)==size and body[-2:]==bytes(2)
    return (*struct.unpack("<ii",body[:8]),body[8:-2].decode())


def reply(sock,identifier,kind):
    sock.sendall(struct.pack("<iii",10,identifier,kind)+bytes(2))


def command(port, key, text):
    def send(sock, identifier, kind, body):
        payload=struct.pack("<ii",identifier,kind)+body.encode("utf-8")+bytes(2)
        sock.sendall(struct.pack("<i",len(payload))+payload)
    with socket.create_connection(("127.0.0.1",port),timeout=5) as sock, sock.makefile("rb") as stream:
        send(sock,1,3,key)
        auth=read_frame(stream)
        if auth[1]==0: auth=read_frame(stream)
        if auth[:2]!=(1,2): raise ValueError("Test server rejected the console session")
        send(sock,2,2,text)
        result=read_frame(stream)
        if result[:2]!=(2,0): raise ValueError("Unexpected test console reply")
        return result[2].strip()


def run(host):
    with (tempfile.TemporaryDirectory() as temp, socket.socket() as listener,
          socket.socket(type=socket.SOCK_DGRAM) as game, socket.socket(type=socket.SOCK_DGRAM) as observations):
        password=secrets.token_hex(20)
        from runtime_fixture import app_command, seed_runtime_fixture
        seed_runtime_fixture(host, temp)
        key=Path(temp)/"rcon.key"
        key.write_text(password,encoding="ascii")
        listener.bind(("127.0.0.1",0))
        listener.listen()
        listener.settimeout(.2)
        game.bind(("127.0.0.1",0))
        game.settimeout(.1)
        with socket.socket(type=socket.SOCK_DGRAM) as reserve:
            reserve.bind(("127.0.0.1",0))
            endpoint=reserve.getsockname()
        proc=subprocess.Popen([*app_command(host),"--assets",temp,"--data",temp,"--port",str(endpoint[1]),
                               "--legacy-rcon-port",str(listener.getsockname()[1]),"--legacy-rcon-password-file",str(key)])
        try:
            hello=dict(v=1,kind="hello",world="new",boot="b:1:1",checkpoint="root",brain="off",experience=False,
                       tick=1,open=True,replyPort=game.getsockname()[1],replyTransport="rcon")
            def send():
                observations.sendto(json.dumps(hello).encode(),endpoint)
            deadline=time.monotonic()+10
            while True:
                assert proc.poll() is None,"Host stopped before RCON login"
                send()
                try:
                    client,_=listener.accept()
                    break
                except TimeoutError:
                    assert time.monotonic()<deadline
            with client,client.makefile("rb") as data:
                client.settimeout(5)
                identifier,kind,secret=read_frame(data)
                assert kind==3 and secrets.compare_digest(secret,password)
                reply(client,identifier,0)
                reply(client,identifier,2)
                def read_command():
                    number,kind,command=read_frame(data)
                    assert kind==2 and command.startswith("/enemy-director-input ")
                    reply(client,number,0)
                    return json.loads(command.partition(" ")[2])
                challenge=read_command()
                assert challenge["kind"]=="challenge"
                hello["challenge"]=challenge["challenge"]
                send()
                for _ in range(10):
                    packet=read_command()
                    if packet["kind"]!="challenge":
                        break
                assert packet["kind"]=="loading" and packet["challenge"]==challenge["challenge"]
                assert packet["session"]
                try:
                    game.recv(1201)
                except TimeoutError:
                    pass
                else:
                    raise AssertionError("Legacy multiplayer reply leaked onto native UDP")
                assert password not in (Path(temp)/"host.log").read_text(encoding="utf8")
        finally:
            proc.terminate()
            proc.wait(timeout=5)
    print("PASS local RCON authentication, ordered challenge and readiness, no UDP reply")


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host",type=Path,required=True)
    run(parser.parse_args().host)
