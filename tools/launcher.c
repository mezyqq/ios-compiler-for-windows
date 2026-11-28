/* launcher.c: ipab-gui.exe, a tiny GUI-subsystem launcher for ipab-gui.ps1.
 * Exists so the window has a real .exe with an icon (taskbar, desktop shortcut,
 * "Open with") and no console flashing up.
 *
 *   windres tools\launcher.rc -O coff -o launcher.res
 *   gcc -O2 -municode -mwindows -o ipab-gui.exe tools\launcher.c launcher.res
 */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <wchar.h>

static const wchar_t *skip_argv0(const wchar_t *p) {
	int q = 0;
	while (*p && (q || (*p != L' ' && *p != L'\t'))) {
		if (*p == L'"') q = !q;
		p++;
	}
	while (*p == L' ' || *p == L'\t') p++;
	return p;
}

int WINAPI wWinMain(HINSTANCE h, HINSTANCE prev, PWSTR cmd, int show) {
	(void)h; (void)prev; (void)cmd; (void)show;
	wchar_t dir[MAX_PATH * 2];
	DWORD n = GetModuleFileNameW(NULL, dir, MAX_PATH * 2);
	if (!n || n >= MAX_PATH * 2) return 1;
	wchar_t *slash = wcsrchr(dir, L'\\');
	if (slash) *slash = 0;

	wchar_t script[MAX_PATH * 2 + 32];
	_snwprintf(script, sizeof script / sizeof *script, L"%ls\\ipab-gui.ps1", dir);
	script[sizeof script / sizeof *script - 1] = 0;
	if (GetFileAttributesW(script) == INVALID_FILE_ATTRIBUTES) {
		MessageBoxW(NULL, L"Рядом с ipab-gui.exe нет ipab-gui.ps1.\nipab-gui.ps1 was not found next to ipab-gui.exe.",
			L"ipab", MB_ICONERROR);
		return 1;
	}

	/* the rest of our command line (e.g. a project path from "Open with") goes through as is */
	const wchar_t *rest = skip_argv0(GetCommandLineW());

	wchar_t ps[MAX_PATH];
	UINT sl = GetSystemDirectoryW(ps, MAX_PATH);
	if (!sl || sl > MAX_PATH - 64) return 1;
	wcscat(ps, L"\\WindowsPowerShell\\v1.0\\powershell.exe");

	size_t len = wcslen(ps) + wcslen(script) + wcslen(rest) + 128;
	wchar_t *line = (wchar_t *)HeapAlloc(GetProcessHeap(), 0, len * sizeof(wchar_t));
	if (!line) return 1;
	_snwprintf(line, len, L"\"%ls\" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File \"%ls\" %ls",
		ps, script, rest);
	line[len - 1] = 0;

	STARTUPINFOW si;
	PROCESS_INFORMATION pi;
	ZeroMemory(&si, sizeof si);
	si.cb = sizeof si;
	si.dwFlags = STARTF_USESHOWWINDOW;
	si.wShowWindow = SW_HIDE;
	if (!CreateProcessW(ps, line, NULL, NULL, FALSE, CREATE_NO_WINDOW, NULL, dir, &si, &pi)) {
		MessageBoxW(NULL, L"Не удалось запустить PowerShell.\nCould not start PowerShell.", L"ipab", MB_ICONERROR);
		return 1;
	}
	CloseHandle(pi.hThread);
	CloseHandle(pi.hProcess);
	return 0;
}
