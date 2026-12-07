"""Keep MATLAB at full speed on battery (Windows power throttling).

On battery, Windows 11 runs programs without a visible window in an
efficiency mode (EcoQoS): low clock speed, on the efficiency cores. MATLAB is
started with -batch and has no window, so on a laptop a run dropped from
about 10 frames a second to about 3. A process can ask for full speed
instead (high quality of service); the app does that for every MATLAB
process it starts. matlab.exe is only a launcher and starts the real
MATLAB.exe as a child a few seconds later, so the process tree is watched
for a while and each process is set once. This changes only those processes,
ends when they exit, and makes no difference on mains power. Windows only:
elsewhere the functions do nothing.
"""
from __future__ import annotations

import ctypes
import sys
import threading
import time
from ctypes import wintypes

WATCH_S = 90        # MATLAB starts its child process within a few seconds
EVERY_S = 2

PROCESS_SET_INFORMATION = 0x0200
PROCESS_QUERY_LIMITED_INFORMATION = 0x1000
PROCESS_POWER_THROTTLING = 4          # ProcessInformationClass
EXECUTION_SPEED = 0x1                 # PROCESS_POWER_THROTTLING_EXECUTION_SPEED
TH32CS_SNAPPROCESS = 0x2
INVALID_HANDLE = ctypes.c_void_p(-1).value


class _ThrottlingState(ctypes.Structure):
    _fields_ = [("Version", wintypes.ULONG), ("ControlMask", wintypes.ULONG), ("StateMask", wintypes.ULONG)]


class _ProcessEntry(ctypes.Structure):
    _fields_ = [("dwSize", wintypes.DWORD), ("cntUsage", wintypes.DWORD),
                ("th32ProcessID", wintypes.DWORD), ("th32DefaultHeapID", ctypes.c_void_p),
                ("th32ModuleID", wintypes.DWORD), ("cntThreads", wintypes.DWORD),
                ("th32ParentProcessID", wintypes.DWORD), ("pcPriClassBase", wintypes.LONG),
                ("dwFlags", wintypes.DWORD), ("szExeFile", wintypes.WCHAR * 260)]


def _kernel32():
    k = ctypes.WinDLL("kernel32", use_last_error=True)
    k.OpenProcess.restype = wintypes.HANDLE
    k.OpenProcess.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
    k.SetProcessInformation.argtypes = (wintypes.HANDLE, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD)
    k.GetProcessInformation.argtypes = (wintypes.HANDLE, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD)
    k.CreateToolhelp32Snapshot.restype = wintypes.HANDLE
    k.CreateToolhelp32Snapshot.argtypes = (wintypes.DWORD, wintypes.DWORD)
    k.Process32FirstW.argtypes = (wintypes.HANDLE, ctypes.POINTER(_ProcessEntry))
    k.Process32NextW.argtypes = (wintypes.HANDLE, ctypes.POINTER(_ProcessEntry))
    return k


def descendants(root: int) -> set[int]:
    """PIDs of the processes started, directly or not, by root."""
    if sys.platform != "win32":
        return set()
    k = _kernel32()
    snap = k.CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0)
    if not snap or snap == INVALID_HANDLE:
        return set()
    children: dict[int, list[int]] = {}
    try:
        e = _ProcessEntry()
        e.dwSize = ctypes.sizeof(e)
        ok = k.Process32FirstW(snap, ctypes.byref(e))
        while ok:
            children.setdefault(e.th32ParentProcessID, []).append(e.th32ProcessID)
            ok = k.Process32NextW(snap, ctypes.byref(e))
    finally:
        k.CloseHandle(snap)
    found: set[int] = set()
    todo = [root]
    while todo:
        for pid in children.get(todo.pop(), []):
            if pid not in found and pid != root:
                found.add(pid)
                todo.append(pid)
    return found


def _set_throttling(pid: int, off: bool) -> bool:
    k = _kernel32()
    h = k.OpenProcess(PROCESS_SET_INFORMATION | PROCESS_QUERY_LIMITED_INFORMATION, False, pid)
    if not h:
        return False
    try:
        st = _ThrottlingState(1, EXECUTION_SPEED if off else 0, 0)
        return bool(k.SetProcessInformation(h, PROCESS_POWER_THROTTLING, ctypes.byref(st), ctypes.sizeof(st)))
    finally:
        k.CloseHandle(h)


def is_full_speed(pid: int) -> bool:
    """True if the process has explicitly asked not to be power throttled."""
    if sys.platform != "win32":
        return False
    k = _kernel32()
    h = k.OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, False, pid)
    if not h:
        return False
    try:
        st = _ThrottlingState(1, 0, 0)
        ok = k.GetProcessInformation(h, PROCESS_POWER_THROTTLING, ctypes.byref(st), ctypes.sizeof(st))
        return bool(ok) and bool(st.ControlMask & EXECUTION_SPEED) and not st.StateMask & EXECUTION_SPEED
    finally:
        k.CloseHandle(h)


def full_speed(pid: int) -> bool:
    """Ask Windows not to power throttle this process. False if it could not be set."""
    return sys.platform == "win32" and _set_throttling(pid, off=True)


def keep_full_speed(root: int, seconds: float = WATCH_S) -> threading.Thread | None:
    """Set full speed for root and the processes it starts, watching for new
    ones for a while in the background."""
    if sys.platform != "win32":
        return None

    def watch() -> None:
        done: set[int] = set()
        end = time.time() + seconds
        while True:
            for pid in {root} | descendants(root):
                if pid not in done and full_speed(pid):
                    done.add(pid)
            if time.time() >= end:
                return
            time.sleep(min(EVERY_S, max(0.0, end - time.time())))

    t = threading.Thread(target=watch, name=f"full-speed-{root}", daemon=True)
    t.start()
    return t
