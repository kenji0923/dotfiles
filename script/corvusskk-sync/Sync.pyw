"""Windowless scheduled entry point; runs sync in-process without child processes."""
import argparse
import ctypes
from ctypes import wintypes
from datetime import datetime, timezone
import json
from pathlib import Path
import sys


def run(config_path):
    config_path = Path(config_path)
    status_path = config_path.with_name('status.json')
    kernel = ctypes.WinDLL('kernel32', use_last_error=True)
    kernel.CreateMutexW.argtypes = [ctypes.c_void_p, wintypes.BOOL, wintypes.LPCWSTR]
    kernel.CreateMutexW.restype = wintypes.HANDLE
    kernel.WaitForSingleObject.argtypes = [wintypes.HANDLE, wintypes.DWORD]
    kernel.WaitForSingleObject.restype = wintypes.DWORD
    kernel.ReleaseMutex.argtypes = [wintypes.HANDLE]
    kernel.CloseHandle.argtypes = [wintypes.HANDLE]
    kernel.GetConsoleWindow.restype = wintypes.HWND
    mutex, locked = None, False
    status = {'time': datetime.now(timezone.utc).isoformat(),
              'console_window': bool(kernel.GetConsoleWindow())}
    exit_code = 1
    try:
        import corvus_sync
        config = json.loads(config_path.read_text(encoding='utf-8-sig'))
        mutex = kernel.CreateMutexW(None, False, 'Local\\CorvusSKK-WordSync-' + config['machine_id'])
        if not mutex:
            raise ctypes.WinError(ctypes.get_last_error())
        wait = kernel.WaitForSingleObject(mutex, 0)
        if wait == 0x102:  # Another scheduled or manual run owns the mutex.
            exit_code = 0
            return 0
        if wait not in (0, 0x80):
            raise ctypes.WinError(ctypes.get_last_error())
        locked = True
        status.update(ok=True, result=corvus_sync.sync(config_path))
        exit_code = 0
    except Exception as error:
        status.update(ok=False, error=f'{type(error).__name__}: {error}')
    finally:
        try:
            if locked or exit_code != 0:
                status['time'] = datetime.now(timezone.utc).isoformat()
                import corvus_sync
                corvus_sync.atomic_write(status_path, (json.dumps(status, ensure_ascii=True, indent=2) + '\n').encode())
        finally:
            if locked:
                kernel.ReleaseMutex(mutex)
            if mutex:
                kernel.CloseHandle(mutex)
    return exit_code


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--config', type=Path, default=Path(__file__).with_name('config.json'))
    args = parser.parse_args()
    sys.exit(run(args.config))
