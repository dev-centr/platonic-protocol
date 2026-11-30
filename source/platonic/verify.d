module platonic.verify;

import std.file : exists, read, write, FileException;
import std.path : baseName, buildPath, dirName;
import std.string : split, strip, toLower;
import std.stdio : File;

import platonic.types;
import platonic.util : isSha256Hex, normalizeLf, parsePin, sha256Hex, urlHost;

enum verifyPin = "pin-verified";
enum verifySidecar = "sidecar-verified";
enum verifyUnsignedDev = "unsigned-dev";

struct ManifestTrust
{
	bool ok;
	string mode;
	string digest;
	string detail;
}

string fileSha256Normalized(string path)
{
	auto raw = cast(ubyte[]) read(path);
	return sha256Hex(normalizeLf(raw));
}

string sidecarPath(string manifestPath)
{
	return manifestPath ~ ".sha256";
}

/// Read a sha256sum-style sidecar (`<hex>  <name>` or a bare hex digest).
string readSidecarDigest(string path)
{
	import std.file : readText;
	auto text = readText(path).strip();
	if (text.length == 0)
		throw new PlatonicException("empty SHA-256 sidecar: " ~ path);
	auto first = text.split()[0].strip().toLower();
	if (!isSha256Hex(first))
		throw new PlatonicException("sidecar is not a 64-character SHA-256 hex digest: " ~ path);
	return first;
}

void writeSidecar(string manifestPath, string digest)
{
	auto name = baseName(manifestPath);
	write(sidecarPath(manifestPath), digest ~ "  " ~ name ~ "\n");
}

ManifestTrust verifyManifestFile(string manifestPath, string pin, bool allowUnsignedDev)
{
	ManifestTrust trust;
	trust.digest = fileSha256Normalized(manifestPath);

	if (pin.length)
	{
		auto expected = parsePin(pin);
		if (expected != trust.digest)
		{
			trust.ok = false;
			trust.detail = "manifest SHA-256 " ~ trust.digest ~ " does not match --pin " ~ expected;
			return trust;
		}
		trust.ok = true;
		trust.mode = verifyPin;
		trust.detail = "manifest pin matched " ~ trust.digest;
		return trust;
	}

	auto side = sidecarPath(manifestPath);
	if (exists(side))
	{
		auto expected = readSidecarDigest(side);
		if (expected != trust.digest)
		{
			trust.ok = false;
			trust.detail = "manifest SHA-256 " ~ trust.digest ~ " does not match sidecar " ~ expected;
			return trust;
		}
		trust.ok = true;
		trust.mode = verifySidecar;
		trust.detail = "manifest sidecar matched " ~ trust.digest;
		return trust;
	}

	if (allowUnsignedDev)
	{
		trust.ok = true;
		trust.mode = verifyUnsignedDev;
		trust.detail = "no pin or sidecar; accepted only because --allow-unsigned-dev was passed";
		return trust;
	}

	trust.ok = false;
	trust.detail = "manifest is unverified (no --pin and no " ~ baseName(side) ~ " sidecar). Refusing to resolve. Pass --pin sha256:<hex> or --allow-unsigned-dev for local testing.";
	return trust;
}

void requireEntryHashes(const ref ResolutionManifest manifest, bool allowUnsignedDev)
{
	foreach (i, entry; manifest.entries)
	{
		auto hex = entry.sha256.strip().toLower();
		if (hex.length == 0)
		{
			if (allowUnsignedDev)
				continue;
			throw new PlatonicException("manifest entry " ~ i.to!string ~ " (" ~ entry.method ~ ") is missing sha256; refusing to resolve");
		}
		if (!isSha256Hex(hex))
			throw new PlatonicException("manifest entry " ~ i.to!string ~ " (" ~ entry.method ~ ") sha256 is not a 64-character hex digest");
	}
}

void requireTrustedHosts(const ref ResolutionManifest manifest, const ref ManifestEntry entry)
{
	if (entry.url.length == 0)
		return;
	auto host = urlHost(entry.url);
	if (host.length == 0)
		throw new PlatonicException("entry " ~ entry.method ~ " has an unusable url: " ~ entry.url);
	if (manifest.trustedHosts.length == 0)
		throw new PlatonicException("manifest lists a download url but has no trustedHosts; refusing host " ~ host);
	foreach (allowed; manifest.trustedHosts)
	{
		if (host == allowed.strip().toLower())
			return;
	}
	throw new PlatonicException("entry " ~ entry.method ~ " points at untrusted host " ~ host ~ "; fail closed");
}

private import std.conv : to;
