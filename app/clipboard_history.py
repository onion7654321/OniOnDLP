"""Small Windows-only fallback for the native clipboard history flyout."""
import asyncio
import ctypes
import sys
import ntpath
import time
from ctypes import wintypes

from .helpers import can_download, extract_urls


def append_missing_links(value, text, mode='auto'):
    existing = set(extract_urls(value or '', mode))
    links = [url for url in extract_urls(text or '', mode)
             if url not in existing and can_download(url)]
    return '\n'.join(filter(None, [(value or '').rstrip(), *links])) if links else value


class WindowsClipboard:
    def __init__(self):
        self.user = ctypes.WinDLL('user32', use_last_error=True)
        self.user.GetForegroundWindow.restype = wintypes.HWND
        self.user.GetClipboardSequenceNumber.restype = wintypes.DWORD
        self.user.GetAsyncKeyState.argtypes = [ctypes.c_int]
        self.user.GetAsyncKeyState.restype = ctypes.c_short
        self.user.GetWindowTextW.argtypes = [wintypes.HWND, wintypes.LPWSTR, ctypes.c_int]
        self.user.GetClassNameW.argtypes = [wintypes.HWND, wintypes.LPWSTR, ctypes.c_int]
        self.user.GetWindowThreadProcessId.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.DWORD)]
        self.kernel = ctypes.WinDLL('kernel32', use_last_error=True)
        self.kernel.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
        self.kernel.OpenProcess.restype = wintypes.HANDLE
        self.kernel.QueryFullProcessImageNameW.argtypes = [wintypes.HANDLE, wintypes.DWORD, wintypes.LPWSTR, ctypes.POINTER(wintypes.DWORD)]
        self.kernel.CloseHandle.argtypes = [wintypes.HANDLE]

    def foreground(self):
        return self.user.GetForegroundWindow()

    def sequence(self):
        return self.user.GetClipboardSequenceNumber()

    def shortcut_down(self):
        # 0x8000 = held right now, 0x0001 = pressed since our last poll.
        # V is tapped quickly, so a plain "is it down this instant" check
        # can land between key-down and key-up and miss the shortcut.
        down = lambda key: bool(self.user.GetAsyncKeyState(key) & 0x8000)
        tapped = lambda key: bool(self.user.GetAsyncKeyState(key) & 0x8001)
        return (down(0x5B) or down(0x5C)) and tapped(0x56)

    def app_window(self, hwnd):
        if not hwnd:
            return False
        title = ctypes.create_unicode_buffer(256)
        self.user.GetWindowTextW(hwnd, title, len(title))
        return title.value == 'OniOnDLP' or title.value.startswith('OniOnDLP ')

    def history_window(self, hwnd):
        if not hwnd:
            return False
        title = ctypes.create_unicode_buffer(256)
        cls = ctypes.create_unicode_buffer(256)
        self.user.GetWindowTextW(hwnd, title, len(title))
        self.user.GetClassNameW(hwnd, cls, len(cls))
        # Some Windows builds move focus to the system input flyout before Flutter gets the key.
        return (cls.value in {'Windows.UI.Core.CoreWindow', 'Windows.UI.Core.CoreComponentInputSource'}
                and title.value.lower() in {'clipboard', 'clipboard history', 'windows input experience', 'coreinput'})

    def system_input_window(self, hwnd):
        if self.history_window(hwnd):
            return True
        pid = wintypes.DWORD()
        self.user.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
        handle = self.kernel.OpenProcess(0x1000, False, pid.value)
        if not handle:
            return False
        try:
            path = ctypes.create_unicode_buffer(1024)
            length = wintypes.DWORD(len(path))
            if not self.kernel.QueryFullProcessImageNameW(handle, 0, path, ctypes.byref(length)):
                return False
            return ntpath.basename(path.value).lower() in {'textinputhost.exe', 'inputapp.exe', 'shellexperiencehost.exe'}
        finally:
            self.kernel.CloseHandle(handle)


async def watch_history(field, clipboard, active, focused, apply, api=None, *,
                        sleep=asyncio.sleep, clock=time.monotonic):
    if api is None:
        if sys.platform != 'win32':
            return
        api = WindowsClipboard()
    # Autofocus can arrive before the desktop window is actually foreground.
    deadline = clock() + 3
    window = api.foreground()
    while active() and not api.app_window(window):
        if clock() >= deadline or not focused():
            return
        await sleep(.1)
        window = api.foreground()
    if not active():
        return
    baseline = api.sequence()
    armed_until = 0.0
    last_focus = clock()
    popup_seen = False
    returned_at = None
    checked_window = None
    system_window = False
    while active():
        now = clock()
        foreground = api.foreground()
        in_app = foreground == window
        if in_app and focused():
            last_focus = now
        if not armed_until and now - last_focus < .65:
            if (in_app and api.shortcut_down()) or (not in_app and api.history_window(foreground)):
                armed_until = now + 45
                popup_seen = False
                returned_at = None
        if armed_until:
            if now >= armed_until:
                return
            if not in_app:
                if foreground != checked_window:
                    checked_window = foreground
                    system_window = bool(foreground and api.system_input_window(foreground))
                if foreground and not system_window:
                    return
                popup_seen = True
                returned_at = None
            elif api.sequence() != baseline:
                # Wait a bit for normal paste so we don't get duplicates.
                await sleep(.25)
                if not active() or api.foreground() != window:
                    return
                try:
                    text = await clipboard.get()
                except Exception:
                    text = None
                if active() and api.foreground() == window and isinstance(text, str):
                    value = append_missing_links(field.value, text)
                    if value != field.value:
                        apply(field, value)
                armed_until = 0.0
                baseline = api.sequence()
                last_focus = clock()
            elif popup_seen:
                if returned_at is None:
                    returned_at = now
                elif now - returned_at > .8:
                    # Escape or a native paste with no clipboard change.
                    armed_until = 0.0
        elif not in_app or not focused():
            if not focused() and now - last_focus >= .65:
                return
            # No clipboard reads while another application has focus.
            await sleep(.15)
        else:
            baseline = api.sequence()
        await sleep(.05)
