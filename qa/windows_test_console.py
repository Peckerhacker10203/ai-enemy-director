"""Private hidden console for a Windows Factorio QA server and its final input read."""
import ctypes
import os
from pathlib import Path
import subprocess
import sys
import threading
import time
from ctypes import wintypes


def hidden_startup():
    startup = subprocess.STARTUPINFO()
    startup.dwFlags |= subprocess.STARTF_USESHOWWINDOW
    startup.wShowWindow = subprocess.SW_HIDE
    return startup


def start_server(command, cwd, output):
    # The console belongs to this controller. Factorio attaches to it at startup.
    return subprocess.Popen([sys.executable, '-B', str(Path(__file__).resolve()), *command],
        cwd=cwd, stdin=subprocess.PIPE, stdout=output, stderr=subprocess.STDOUT,
        creationflags=subprocess.CREATE_NEW_CONSOLE, startupinfo=hidden_startup())


def wake_server(controller):
    controller.stdin.write(b'wake\n')
    controller.stdin.flush()


class KeyEvent(ctypes.Structure):
    _fields_ = [('down', wintypes.BOOL), ('repeat', wintypes.WORD), ('key', wintypes.WORD),
                ('scan', wintypes.WORD), ('char', wintypes.WCHAR), ('state', wintypes.DWORD)]


class InputRecord(ctypes.Structure):
    _fields_ = [('kind', wintypes.WORD), ('event', KeyEvent)]


def enter_private_console(pid):
    kernel = ctypes.windll.kernel32
    members = (wintypes.DWORD * 8)()
    count = kernel.GetConsoleProcessList(members, len(members))
    if count != 2 or set(members[:count]) != {os.getpid(), pid}:
        return
    kernel.CreateFileW.restype = wintypes.HANDLE
    handle = kernel.CreateFileW('CONIN$', 0xc0000000, 3, None, 3, 0, None)
    if handle == wintypes.HANDLE(-1).value:
        raise ctypes.WinError()
    try:
        key_down = InputRecord(1, KeyEvent(True, 1, 13, 0, '\r', 0))
        key_up = InputRecord(1, KeyEvent(False, 1, 13, 0, '\r', 0))
        events = (InputRecord * 2)(key_down, key_up)
        written = wintypes.DWORD()
        ok = kernel.WriteConsoleInputW(wintypes.HANDLE(handle), events, len(events), ctypes.byref(written))
        if not ok or written.value != len(events):
            raise ctypes.WinError()
    finally:
        kernel.CloseHandle(wintypes.HANDLE(handle))


def run_child(command):
    wake, parent_closed = threading.Event(), threading.Event()

    def read_control():
        try:
            while os.read(0, 32):
                wake.set()
        finally:
            parent_closed.set()

    threading.Thread(target=read_control, daemon=True).start()
    server = subprocess.Popen(command, stdin=subprocess.DEVNULL, startupinfo=hidden_startup())
    try:
        while server.poll() is None and not parent_closed.is_set():
            if wake.is_set():
                enter_private_console(server.pid)
            time.sleep(.25)
    finally:
        if server.poll() is None:
            server.terminate()
        server.wait(10)
    return server.returncode


if __name__ == '__main__':
    raise SystemExit(run_child(sys.argv[1:]))
