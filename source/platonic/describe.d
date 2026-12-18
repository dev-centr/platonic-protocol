module platonic.describe;

import std.algorithm : canFind, startsWith;
import std.array : appender, split;
import std.conv : to;
import std.file : exists, readText;
import std.path : buildPath;
import std.process : environment, execute;
import std.string : chomp, indexOf, strip, toLower;
import std.uni : sicmp;

import platonic.config;
import platonic.types;
import platonic.util : commandExists, findCommand, normalizeArch;

private struct ManagerSpec
{
	string id;
	string[] executables;
	string[] scopes;
}

private immutable ManagerSpec[] managerSpecs = [
	ManagerSpec("winget", ["winget"], [scopePerUser, scopePerMachine]),
	ManagerSpec("scoop", ["scoop"], [scopePerUser]),
	ManagerSpec("choco", ["choco"], [scopePerMachine]),
	ManagerSpec("brew", ["brew"], [scopePerUser, scopePerMachine]),
	ManagerSpec("flatpak", ["flatpak"], [scopePerUser, scopePerMachine]),
	ManagerSpec("snap", ["snap"], [scopePerMachine]),
	ManagerSpec("apt", ["apt", "apt-get"], [scopePerMachine]),
	ManagerSpec("dnf", ["dnf"], [scopePerMachine]),
	ManagerSpec("yum", ["yum"], [scopePerMachine]),
	ManagerSpec("zypper", ["zypper"], [scopePerMachine]),
	ManagerSpec("pacman", ["pacman"], [scopePerMachine]),
	ManagerSpec("apk", ["apk"], [scopePerMachine]),
	ManagerSpec("nix", ["nix", "nix-env"], [scopePerUser, scopePerMachine]),
	ManagerSpec("pkg", ["pkg"], [scopePerMachine]),
];

/// Probe the current process's host and apply optional owner preference.
PlatformDescriptor describeHost(string configPath = "")
{
	PlatformDescriptor d;
	d.descriptorVersion = descriptorVersionCurrent;
	fillOs(d);
	fillArch(d);
	fillLibc(d);
	fillContext(d);
	fillScopes(d);
	auto detected = detectPackageManagers();
	auto preferred = loadPreferenceOrder(configPath.length ? configPath : defaultConfigPath());
	d.packageManagers = applyPreference(detected, preferred, d.os.family);
	return d;
}

string describeHuman(const ref PlatformDescriptor d, string configPathUsed = "")
{
	auto ap = appender!string();
	ap.put("Platonic Protocol platform descriptor (v");
	ap.put(d.descriptorVersion);
	ap.put(")\n\n");
	ap.put("OS      : ");
	ap.put(d.os.id);
	if (d.os.version_.length)
	{
		ap.put(" ");
		ap.put(d.os.version_);
	}
	ap.put(" (family ");
	ap.put(d.os.family);
	if (d.os.idLike.length)
	{
		ap.put(", idLike ");
		ap.put(d.os.idLike.joinComma());
	}
	ap.put(")\n");
	ap.put("Arch    : native ");
	ap.put(d.arch.native);
	ap.put(", process ");
	ap.put(d.arch.process);
	ap.put("\n");
	ap.put("Libc    : ");
	ap.put(d.libc.family);
	if (d.libc.version_.length)
	{
		ap.put(" ");
		ap.put(d.libc.version_);
	}
	ap.put("\n");
	ap.put("Context : wsl=");
	ap.put(d.context.wsl ? "true" : "false");
	ap.put(", container=");
	ap.put(d.context.container ? "true" : "false");
	ap.put("\n\n");
	ap.put("Scopes\n");
	ap.put("  perUser     : ");
	ap.put(d.scopes.perUser);
	ap.put("\n");
	ap.put("  perMachine  : ");
	ap.put(d.scopes.perMachine);
	ap.put("\n\n");
	ap.put("Package managers (owner preference order)\n");
	if (d.packageManagers.length == 0)
		ap.put("  (none detected)\n");
	else
	{
		foreach (i, pm; d.packageManagers)
		{
			ap.put("  ");
			ap.put((i + 1).to!string);
			ap.put(". ");
			ap.put(pm.id);
			ap.put("    (");
			ap.put(pm.scopes.joinComma());
			ap.put(")\n");
		}
	}
	if (configPathUsed.length)
	{
		ap.put("\nPreference file: ");
		ap.put(configPathUsed);
		ap.put("\n");
	}
	return ap.data;
}

private string joinComma(const(string)[] items)
{
	import std.array : join;
	return items.join(", ");
}

private void fillOs(ref PlatformDescriptor d)
{
	version (Windows)
	{
		d.os.family = "windows";
		d.os.id = "windows";
		d.os.idLike = [];
		d.os.version_ = windowsNtVersion();
	}
	else version (OSX)
	{
		d.os.family = "macos";
		d.os.id = "macos";
		d.os.idLike = [];
		d.os.version_ = capture(["sw_vers", "-productVersion"]);
	}
	else version (linux)
	{
		d.os.family = "linux";
		auto osr = parseOsRelease(readOsRelease());
		d.os.id = osr.id.length ? osr.id : "linux";
		d.os.idLike = osr.idLike;
		d.os.version_ = osr.version_;
	}
	else version (FreeBSD)
	{
		d.os.family = "freebsd";
		d.os.id = "freebsd";
		d.os.idLike = [];
		d.os.version_ = unameRelease();
	}
	else version (OpenBSD)
	{
		d.os.family = "openbsd";
		d.os.id = "openbsd";
		d.os.idLike = [];
		d.os.version_ = unameRelease();
	}
	else version (NetBSD)
	{
		d.os.family = "netbsd";
		d.os.id = "netbsd";
		d.os.idLike = [];
		d.os.version_ = unameRelease();
	}
	else version (DragonFlyBSD)
	{
		d.os.family = "dragonfly";
		d.os.id = "dragonfly";
		d.os.idLike = [];
		d.os.version_ = unameRelease();
	}
	else
	{
		d.os.family = "unknown";
		d.os.id = "unknown";
		d.os.version_ = "";
	}
}

struct OsRelease
{
	string id;
	string[] idLike;
	string version_;
}

OsRelease parseOsRelease(string text)
{
	OsRelease r;
	foreach (line; text.split("\n"))
	{
		auto s = line.strip();
		if (s.length == 0 || s.startsWith("#"))
			continue;
		auto eq = s.indexOf('=');
		if (eq <= 0)
			continue;
		auto key = s[0 .. eq];
		auto val = unquote(s[eq + 1 .. $].strip());
		if (key == "ID")
			r.id = val;
		else if (key == "ID_LIKE")
			r.idLike = val.split();
		else if (key == "VERSION_ID")
			r.version_ = val;
	}
	return r;
}

private string unquote(string s)
{
	s = s.strip();
	if (s.length >= 2 && ((s[0] == '"' && s[$ - 1] == '"') || (s[0] == '\'' && s[$ - 1] == '\'')))
		return s[1 .. $ - 1];
	return s;
}

private string readOsRelease()
{
	foreach (p; ["/etc/os-release", "/usr/lib/os-release"])
	{
		if (exists(p))
		{
			try
				return readText(p);
			catch (Exception)
			{
			}
		}
	}
	return "";
}

private void fillArch(ref PlatformDescriptor d)
{
	version (Windows)
	{
		windowsArch(d.arch);
	}
	else version (OSX)
	{
		macosArch(d.arch);
	}
	else
	{
		auto machine = unameMachine();
		d.arch.process = normalizeArch(machine);
		d.arch.native = d.arch.process;
	}
}

private void fillLibc(ref PlatformDescriptor d)
{
	version (Windows)
	{
		d.libc.family = "ucrt";
		d.libc.version_ = windowsFileVersion(buildPath(environment.get("SystemRoot", `C:\Windows`), "System32", "ucrtbase.dll"));
		if (d.libc.version_.length == 0)
			d.libc.version_ = d.os.version_;
	}
	else version (OSX)
	{
		d.libc.family = "libSystem";
		d.libc.version_ = d.os.version_;
	}
	else version (linux)
	{
		linuxLibc(d.libc);
	}
	else version (FreeBSD)
	{
		d.libc.family = "freebsd";
		d.libc.version_ = d.os.version_;
	}
	else
	{
		d.libc.family = "unknown";
	}
}

private void linuxLibc(ref LibcInfo libc)
{
	if (muslLoaderPresent())
	{
		libc.family = "musl";
		libc.version_ = muslVersion();
		return;
	}
	version (CRuntime_Glibc)
	{
		libc.family = "glibc";
		libc.version_ = gnuLibcVersion();
		if (libc.version_.length)
			return;
	}
	auto ldd = capture(["ldd", "--version"]);
	auto lower = ldd.toLower();
	if (lower.canFind("musl"))
	{
		libc.family = "musl";
		libc.version_ = firstVersionToken(ldd);
		return;
	}
	if (lower.canFind("glibc") || lower.canFind("gnu libc") || lower.canFind("ldd (gnu"))
	{
		libc.family = "glibc";
		libc.version_ = firstVersionToken(ldd);
		return;
	}
	if (muslLoaderPresent())
	{
		libc.family = "musl";
		return;
	}
	libc.family = "glibc";
	libc.version_ = gnuLibcVersion();
}

private bool muslLoaderPresent()
{
	foreach (p; [
		"/lib/ld-musl-x86_64.so.1",
		"/lib/ld-musl-aarch64.so.1",
		"/lib/ld-musl-armhf.so.1",
		"/lib/ld-musl-i386.so.1",
		"/lib/libc.musl-x86_64.so.1"
	])
	{
		if (exists(p))
			return true;
	}
	return false;
}

private string muslVersion()
{
	foreach (p; ["/lib/ld-musl-x86_64.so.1", "/lib/ld-musl-aarch64.so.1"])
	{
		if (exists(p))
		{
			auto outp = capture([p]);
			auto v = firstVersionToken(outp);
			if (v.length)
				return v;
		}
	}
	return "";
}

version (CRuntime_Glibc)
	private extern (C) const(char)* gnu_get_libc_version() nothrow @nogc;

private string gnuLibcVersion()
{
	version (CRuntime_Glibc)
	{
		import std.string : fromStringz;
		auto p = gnu_get_libc_version();
		if (p !is null)
			return fromStringz(p).idup;
	}
	return "";
}

private string firstVersionToken(string text)
{
	import std.ascii : isDigit;
	import std.regex : matchFirst, regex;
	auto m = matchFirst(text, regex(`([0-9]+\.[0-9]+([0-9.]*))`));
	if (m)
		return m.hit;
	return "";
}

private void fillContext(ref PlatformDescriptor d)
{
	d.context.wsl = detectWsl();
	d.context.container = detectContainer();
}

bool detectWsl()
{
	if (environment.get("WSL_DISTRO_NAME", "").length)
		return true;
	if (environment.get("WSL_INTEROP", "").length)
		return true;
	if (exists("/proc/sys/fs/binfmt_misc/WSLInterop"))
		return true;
	if (exists("/proc/version"))
	{
		try
		{
			auto v = readText("/proc/version");
			if (v.canFind("Microsoft") || v.canFind("WSL"))
				return true;
		}
		catch (Exception)
		{
		}
	}
	return false;
}

bool detectContainer()
{
	if (exists("/.dockerenv") || exists("/run/.containerenv"))
		return true;
	foreach (key; ["CONTAINER", "container", "KUBERNETES_SERVICE_HOST"])
	{
		if (environment.get(key, "").length)
			return true;
	}
	foreach (p; ["/proc/1/cgroup", "/proc/self/cgroup"])
	{
		if (!exists(p))
			continue;
		try
		{
			auto text = readText(p).toLower();
			foreach (token; ["docker", "lxc", "kubepods", "containerd", "podman", "libpod", "nspawn"])
			{
				if (text.canFind(token))
					return true;
			}
		}
		catch (Exception)
		{
		}
	}
	return false;
}

private void fillScopes(ref PlatformDescriptor d)
{
	d.scopes.perUser = scopeAllowed;
	version (Windows)
	{
		d.scopes.perMachine = windowsIsAdmin() ? scopeAllowed : scopeNeedsElevation;
	}
	else
	{
		import core.sys.posix.unistd : geteuid;
		d.scopes.perMachine = geteuid() == 0 ? scopeAllowed : scopeNeedsElevation;
	}
}

private PackageManager[] detectPackageManagers()
{
	PackageManager[] found;
	foreach (spec; managerSpecs)
	{
		string[] extras;
		version (Windows)
			extras = windowsExtraPaths(spec.id);
		bool present = false;
		foreach (exe; spec.executables)
		{
			if (commandExists(exe, extras))
			{
				present = true;
				break;
			}
		}
		if (present)
			found ~= PackageManager(spec.id, spec.scopes.dup);
	}
	return found;
}

private string[] windowsExtraPaths(string id)
{
	string[] paths;
	version (Windows)
	{
		auto home = environment.get("USERPROFILE", "");
		auto local = environment.get("LOCALAPPDATA", "");
		auto programData = environment.get("ProgramData", `C:\ProgramData`);
		if (id == "winget")
		{
			if (local.length)
				paths ~= buildPath(local, "Microsoft", "WindowsApps", "winget.exe");
		}
		else if (id == "scoop")
		{
			if (home.length)
			{
				paths ~= buildPath(home, "scoop", "shims", "scoop.cmd");
				paths ~= buildPath(home, "scoop", "shims", "scoop.exe");
			}
		}
		else if (id == "choco")
		{
			paths ~= buildPath(programData, "chocolatey", "bin", "choco.exe");
		}
	}
	return paths;
}

private string capture(string[] cmd)
{
	try
	{
		auto r = execute(cmd);
		auto outp = (r.output.length ? r.output : "").strip();
		return outp;
	}
	catch (Exception)
	{
		return "";
	}
}

private string unameMachine()
{
	version (Posix)
	{
		import core.sys.posix.sys.utsname : uname, utsname;
		import std.string : fromStringz;
		utsname u;
		if (uname(&u) == 0)
			return fromStringz(u.machine.ptr).idup;
	}
	return compileTimeArch();
}

private string unameRelease()
{
	version (Posix)
	{
		import core.sys.posix.sys.utsname : uname, utsname;
		import std.string : fromStringz;
		utsname u;
		if (uname(&u) == 0)
			return fromStringz(u.release.ptr).idup;
	}
	return "";
}

private string compileTimeArch()
{
	version (X86_64)
		return "x86_64";
	else version (AArch64)
		return "arm64";
	else version (X86)
		return "x86";
	else version (ARM)
		return "armv7";
	else version (RISCV64)
		return "riscv64";
	else
		return "unknown";
}

version (Windows)
{
	import core.sys.windows.windows;
	import core.sys.windows.winbase;
	import core.sys.windows.winnt;
	import std.string : fromStringz;
	import std.utf : toUTF16z, toUTF8;
	import std.exception : assumeWontThrow;

	struct RTL_OSVERSIONINFOW
	{
		uint dwOSVersionInfoSize;
		uint dwMajorVersion;
		uint dwMinorVersion;
		uint dwBuildNumber;
		uint dwPlatformId;
		wchar[128] szCSDVersion;
	}

	extern (Windows) alias FnRtlGetVersion = int function(RTL_OSVERSIONINFOW* info);
	extern (Windows) alias FnIsWow64Process2 = int function(HANDLE, ushort*, ushort*);
	extern (Windows) alias FnIsWow64Process = int function(HANDLE, BOOL*);

	enum IMAGE_FILE_MACHINE_UNKNOWN_VAL = 0;
	enum IMAGE_FILE_MACHINE_I386_VAL = 0x014c;
	enum IMAGE_FILE_MACHINE_AMD64_VAL = 0x8664;
	enum IMAGE_FILE_MACHINE_ARM64_VAL = 0xaa64;
	enum IMAGE_FILE_MACHINE_ARM64EC_VAL = 0xa641;
	enum IMAGE_FILE_MACHINE_ARMNT_VAL = 0x01c4;

	private string machineToArch(ushort machine)
	{
		switch (machine)
		{
		case IMAGE_FILE_MACHINE_AMD64_VAL:
			return "x86_64";
		case IMAGE_FILE_MACHINE_ARM64_VAL:
		case IMAGE_FILE_MACHINE_ARM64EC_VAL:
			return "arm64";
		case IMAGE_FILE_MACHINE_I386_VAL:
			return "x86";
		case IMAGE_FILE_MACHINE_ARMNT_VAL:
			return "armv7";
		default:
			return "";
		}
	}

	private void* kernel32Proc(const(char)* name)
	{
		auto mod = GetModuleHandleA("kernel32.dll");
		if (mod is null)
			return null;
		return GetProcAddress(mod, name);
	}

	string windowsNtVersion()
	{
		auto ntdll = GetModuleHandleA("ntdll.dll");
		if (ntdll !is null)
		{
			auto fn = cast(FnRtlGetVersion) GetProcAddress(ntdll, "RtlGetVersion");
			if (fn !is null)
			{
				RTL_OSVERSIONINFOW info;
				info.dwOSVersionInfoSize = RTL_OSVERSIONINFOW.sizeof;
				if (fn(&info) == 0)
					return info.dwMajorVersion.to!string ~ "." ~ info.dwMinorVersion.to!string ~ "." ~ info.dwBuildNumber.to!string;
			}
		}
		return "";
	}

	void windowsArch(ref ArchInfo arch)
	{
		arch.process = compileTimeArch();
		arch.native = arch.process;

		auto fn2 = cast(FnIsWow64Process2) kernel32Proc("IsWow64Process2");
		if (fn2 !is null)
		{
			ushort processMachine;
			ushort nativeMachine;
			if (fn2(GetCurrentProcess(), &processMachine, &nativeMachine) != 0)
			{
				auto native = machineToArch(nativeMachine);
				if (native.length)
					arch.native = native;
				auto proc = machineToArch(processMachine);
				if (processMachine == IMAGE_FILE_MACHINE_UNKNOWN_VAL || proc.length == 0)
					arch.process = compileTimeArch();
				else
					arch.process = proc;
				return;
			}
		}

		auto wow = environment.get("PROCESSOR_ARCHITEW6432", "");
		if (wow.length)
		{
			arch.native = normalizeArch(wow);
			auto procEnv = environment.get("PROCESSOR_ARCHITECTURE", "");
			if (procEnv.length)
				arch.process = normalizeArch(procEnv);
			return;
		}

		auto procEnv = environment.get("PROCESSOR_ARCHITECTURE", "");
		if (procEnv.length)
		{
			arch.native = normalizeArch(procEnv);
			arch.process = compileTimeArch();
		}

		auto fn1 = cast(FnIsWow64Process) kernel32Proc("IsWow64Process");
		if (fn1 !is null)
		{
			BOOL wow64;
			if (fn1(GetCurrentProcess(), &wow64) != 0 && wow64)
			{
				if (arch.native == "x86")
					arch.native = "x86_64";
				arch.process = compileTimeArch();
			}
		}
	}

	bool windowsIsAdmin()
	{
		SID_IDENTIFIER_AUTHORITY ntAuth;
		ntAuth.Value = [0, 0, 0, 0, 0, 5];
		PSID adminGroup;
		if (!AllocateAndInitializeSid(&ntAuth, 2, SECURITY_BUILTIN_DOMAIN_RID,
				DOMAIN_ALIAS_RID_ADMINS, 0, 0, 0, 0, 0, 0, &adminGroup))
			return false;
		scope (exit)
			FreeSid(adminGroup);
		BOOL member;
		if (!CheckTokenMembership(null, adminGroup, &member))
			return false;
		return member != 0;
	}

	string windowsFileVersion(string path)
	{
		import core.sys.windows.winver : GetFileVersionInfoSizeW, GetFileVersionInfoW, VerQueryValueW, VS_FIXEDFILEINFO;

		if (!exists(path))
			return "";
		auto wpath = path.toUTF16z();
		uint dummy;
		auto size = GetFileVersionInfoSizeW(wpath, &dummy);
		if (size == 0)
			return "";
		auto buf = new ubyte[size];
		if (!GetFileVersionInfoW(wpath, 0, size, buf.ptr))
			return "";
		uint len;
		void* block;
		if (!VerQueryValueW(buf.ptr, "\\".toUTF16z(), &block, &len) || block is null || len < VS_FIXEDFILEINFO.sizeof)
			return "";
		auto info = cast(VS_FIXEDFILEINFO*) block;
		auto major = (info.dwFileVersionMS >> 16) & 0xffff;
		auto minor = info.dwFileVersionMS & 0xffff;
		auto build = (info.dwFileVersionLS >> 16) & 0xffff;
		auto rev = info.dwFileVersionLS & 0xffff;
		return major.to!string ~ "." ~ minor.to!string ~ "." ~ build.to!string ~ "." ~ rev.to!string;
	}

	pragma(lib, "advapi32");
	pragma(lib, "version");
}

version (OSX)
{
	void macosArch(ref ArchInfo arch)
	{
		int translated;
		int arm64;
		if (sysctlInt("sysctl.proc_translated", translated) && translated == 1)
		{
			arch.native = "arm64";
			arch.process = "x86_64";
			return;
		}
		if (sysctlInt("hw.optional.arm64", arm64) && arm64 == 1)
		{
			arch.native = "arm64";
			arch.process = compileTimeArch();
			if (arch.process == "unknown")
				arch.process = normalizeArch(unameMachine());
			return;
		}
		auto machine = normalizeArch(unameMachine());
		arch.native = machine;
		arch.process = machine;
	}

	private extern (C) int sysctlbyname(const(char)* name, void* oldp, size_t* oldlenp, void* newp, size_t newlen);

	private bool sysctlInt(string name, ref int value)
	{
		import std.string : toStringz;
		int v;
		size_t len = v.sizeof;
		if (sysctlbyname(name.toStringz(), &v, &len, null, 0) != 0)
			return false;
		value = v;
		return true;
	}
}
