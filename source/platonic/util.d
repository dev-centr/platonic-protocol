module platonic.util;

import std.algorithm : canFind, map, startsWith;
import std.array : array, split;
import std.ascii : isHexDigit;
import std.conv : to;
import std.digest.sha : SHA256, toHexString, LetterCase;
import std.file : exists, isFile;
import std.path : buildPath, extension, pathSeparator;
import std.process : environment;
import std.range : empty;
import std.string : strip, toLower;
import std.uni : sicmp;

/// Map ecosystem CPU names onto the descriptor vocabulary.
string normalizeArch(string raw)
{
	auto s = raw.strip().toLower();
	if (s == "amd64" || s == "x64" || s == "x86_64" || s == "x86-64")
		return "x86_64";
	if (s == "aarch64" || s == "arm64" || s == "arm64e")
		return "arm64";
	if (s == "i386" || s == "i686" || s == "x86" || s == "ia32")
		return "x86";
	if (s == "armv7" || s == "armv7l" || s == "armhf" || s == "arm")
		return "armv7";
	if (s == "riscv64" || s == "riscv64gc")
		return "riscv64";
	if (s == "ppc64le" || s == "powerpc64le")
		return "ppc64le";
	if (s == "s390x")
		return "s390x";
	return s.length ? s : "unknown";
}

/// Strip CR bytes so a Windows checkout and a Unix checkout hash the same manifest.
ubyte[] normalizeLf(const(ubyte)[] data)
{
	auto outBuf = new ubyte[data.length];
	size_t n;
	foreach (b; data)
	{
		if (b != 0x0d)
			outBuf[n++] = b;
	}
	return outBuf[0 .. n];
}

string sha256Hex(const(ubyte)[] data)
{
	SHA256 hash;
	hash.start();
	hash.put(data);
	auto result = hash.finish();
	return result.toHexString!(LetterCase.lower).idup;
}

string sha256Text(string text)
{
	return sha256Hex(cast(const(ubyte)[]) text);
}

bool isSha256Hex(string s)
{
	if (s.length != 64)
		return false;
	foreach (c; s)
	{
		if (!isHexDigit(c))
			return false;
	}
	return true;
}

string parsePin(string pin)
{
	auto s = pin.strip();
	if (s.length == 0)
		return "";
	foreach (prefix; ["sha256:", "SHA256:", "sha-256:"])
	{
		if (s.length > prefix.length && sicmp(s[0 .. prefix.length], prefix) == 0)
		{
			s = s[prefix.length .. $].strip();
			break;
		}
	}
	if (!isSha256Hex(s))
		throw new Exception("pin is not a 64-character SHA-256 hex digest: " ~ pin);
	return s.toLower();
}

/// Locate an executable on PATH, plus optional well-known extra paths.
string findCommand(string name, const(string)[] extraPaths = null)
{
	foreach (candidate; extraPaths)
	{
		if (candidate.length && exists(candidate) && isFile(candidate))
			return candidate;
	}

	if (name.canFind('/') || name.canFind('\\'))
	{
		if (exists(name) && isFile(name))
			return name;
	}

	string[] exts = [""];
	version (Windows)
	{
		auto pathext = environment.get("PATHEXT", ".EXE;.CMD;.BAT;.COM");
		foreach (ext; pathext.split(";"))
		{
			auto e = ext.strip();
			if (e.length)
				exts ~= e;
		}
	}

	auto alreadyExt = extension(name).length > 0;
	auto path = environment.get("PATH", "");
	foreach (dir; path.split(pathSeparator))
	{
		dir = dir.strip();
		if (dir.empty)
			continue;
		if (alreadyExt)
		{
			auto p = buildPath(dir, name);
			if (exists(p) && isFile(p))
				return p;
		}
		else
		{
			foreach (ext; exts)
			{
				auto p = buildPath(dir, name ~ ext);
				if (exists(p) && isFile(p))
					return p;
			}
		}
	}
	return "";
}

bool commandExists(string name, const(string)[] extraPaths = null)
{
	return findCommand(name, extraPaths).length > 0;
}

string jsonEscape(string s)
{
	import std.array : appender;
	auto ap = appender!string();
	ap.reserve(s.length + 8);
	foreach (dchar c; s)
	{
		switch (c)
		{
		case '"':
			ap.put("\\\"");
			break;
		case '\\':
			ap.put("\\\\");
			break;
		case '\b':
			ap.put("\\b");
			break;
		case '\f':
			ap.put("\\f");
			break;
		case '\n':
			ap.put("\\n");
			break;
		case '\r':
			ap.put("\\r");
			break;
		case '\t':
			ap.put("\\t");
			break;
		default:
			if (c < 0x20)
			{
				import std.format : formattedWrite;
				ap.formattedWrite("\\u%04x", cast(uint) c);
			}
			else
				ap.put(c);
		}
	}
	return ap.data;
}

/// Hostname of an http(s) URL, lowercase, or empty if it cannot be parsed.
string urlHost(string url)
{
	import std.string : indexOf;
	auto s = url.strip();
	auto scheme = s.indexOf("://");
	if (scheme < 0)
		return "";
	auto rest = s[scheme + 3 .. $];
	auto slash = rest.indexOf('/');
	auto head = slash < 0 ? rest : rest[0 .. slash];
	auto at = head.indexOf('@');
	if (at >= 0)
		head = head[at + 1 .. $];
	auto colon = head.indexOf(':');
	if (colon >= 0)
		head = head[0 .. colon];
	return head.toLower();
}
