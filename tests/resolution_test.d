module resolution_test;

import std.algorithm : canFind;
import std.exception : assertThrown, assertNotThrown;
import std.file : exists, mkdirRecurse, readText, tempDir, write, remove;
import std.path : buildNormalizedPath, buildPath, dirName;
import std.string : strip;

import platonic;

private string repoRoot()
{
	return buildNormalizedPath(dirName(dirName(__FILE_FULL_PATH__)));
}

private string fixture(string rel)
{
	return buildPath(repoRoot(), "tests", "fixtures", rel);
}

private string exampleManifest()
{
	return buildPath(repoRoot(), "examples", "devcentr.manifest.json");
}

private PlatformDescriptor loadFixture(string name)
{
	return parseDescriptor(readText(fixture(name)));
}

unittest
{
	foreach (name; [
		"windows.descriptor.json",
		"macos-rosetta.descriptor.json",
		"ubuntu.descriptor.json",
		"alpine.descriptor.json"
	])
	{
		auto d = loadFixture(name);
		assert(d.descriptorVersion == "0.1", name);
		auto json = descriptorToJson(d);
		auto again = parseDescriptor(json);
		assert(again.os.family == d.os.family, name);
		assert(again.arch.native == d.arch.native, name);
		assert(again.arch.process == d.arch.process, name);
		assert(again.scopes.perUser == "allowed", name);
		assert(again.scopes.perMachine == "needs-elevation" || again.scopes.perMachine == "allowed", name);
	}
}

unittest
{
	auto win = loadFixture("windows.descriptor.json");
	assert(win.os.family == "windows");
	assert(win.arch.native == "x86_64");
	assert(win.packageManagers[0].id == "winget");
	auto mac = loadFixture("macos-rosetta.descriptor.json");
	assert(mac.arch.native == "arm64");
	assert(mac.arch.process == "x86_64");
	auto ubuntu = loadFixture("ubuntu.descriptor.json");
	assert(ubuntu.os.id == "ubuntu");
	assert(ubuntu.os.idLike == ["debian"]);
	assert(ubuntu.libc.family == "glibc");
	auto alpine = loadFixture("alpine.descriptor.json");
	assert(alpine.os.id == "alpine");
	assert(alpine.libc.family == "musl");
	assert(alpine.context.container);
}

unittest
{
	auto detected = [
		PackageManager("choco", [scopePerMachine]),
		PackageManager("winget", [scopePerUser, scopePerMachine]),
		PackageManager("scoop", [scopePerUser]),
	];
	auto ordered = applyPreference(detected, ["scoop", "winget"], "windows");
	assert(ordered.length == 3);
	assert(ordered[0].id == "scoop");
	assert(ordered[1].id == "winget");
	assert(ordered[2].id == "choco");

	auto fallback = applyPreference(detected, [], "windows");
	assert(fallback[0].id == "winget");
	assert(fallback[1].id == "scoop");
	assert(fallback[2].id == "choco");
}

unittest
{
	assert(normalizeArch("AMD64") == "x86_64");
	assert(normalizeArch("aarch64") == "arm64");
	assert(normalizeArch("x86_64") == "x86_64");
	assert(normalizeArch("i686") == "x86");
}

unittest
{
	auto text = "ID=ubuntu\nID_LIKE=debian\nVERSION_ID=\"24.04\"\n";
	auto osr = parseOsRelease(text);
	assert(osr.id == "ubuntu");
	assert(osr.idLike == ["debian"]);
	assert(osr.version_ == "24.04");
}

private InstallPlan resolveExample(string descriptorName, string preferArch = preferArchNative)
{
	ResolveInput input;
	input.manifestPath = exampleManifest();
	input.descriptorPath = fixture(descriptorName);
	input.preferArch = preferArch;
	return resolveFromFiles(input);
}

unittest
{
	auto plan = resolveExample("windows.descriptor.json");
	assert(plan.purl == "pkg:github/dev-centr/devcentr");
	assert(plan.chosen.method == "winget");
	assert(plan.chosen.id == "DevCentr.DevCentr");
	assert(plan.chosen.scope_ == "perUser");
	assert(plan.chosen.verification == verifySidecar);
	assert(plan.executed == false);
	assert(plan.installCoordinator.termsAccepted == false);
	assert(plan.installCoordinator.scope_ == "perUser");
	assert(plan.installCoordinator.steps.length == 1);
	assert(plan.installCoordinator.steps[0].kind == "shell");
	assert(plan.alternatives.length >= 1);
	assert(plan.alternatives[0].method == "scoop" || plan.alternatives[0].method == "archive");
}

unittest
{
	auto plan = resolveExample("ubuntu.descriptor.json");
	assert(plan.chosen.method == "flatpak");
	assert(plan.chosen.id == "org.devcentr.DevCentr");
	bool sawApt = false;
	bool sawTar = false;
	foreach (alt; plan.alternatives)
	{
		if (alt.method == "apt")
			sawApt = true;
		if (alt.method == "archive")
			sawTar = true;
	}
	assert(sawApt);
	assert(sawTar);
}

unittest
{
	auto plan = resolveExample("alpine.descriptor.json");
	assert(plan.chosen.method == "apk");
	assert(plan.chosen.libc == "musl" || plan.alternatives.length > 0);
	bool sawMuslTar = false;
	foreach (alt; plan.alternatives)
	{
		if (alt.method == "archive" && alt.libc == "musl")
			sawMuslTar = true;
	}
	assert(sawMuslTar);
}

unittest
{
	auto brewPlan = resolveExample("macos-rosetta.descriptor.json", preferArchNative);
	assert(brewPlan.chosen.method == "brew");

	auto mac = loadFixture("macos-rosetta.descriptor.json");
	mac.packageManagers = [];
	auto manifest = parseManifest(readText(exampleManifest()));
	ResolveOptions opt;
	opt.preferArch = preferArchNative;
	opt.manifestSource = exampleManifest();
	opt.verification = verifySidecar;
	auto nativePlan = resolvePlan(manifest, mac, opt);
	assert(nativePlan.chosen.method == "archive");
	assert(nativePlan.chosen.arch == "arm64");

	opt.preferArch = preferArchProcess;
	auto processPlan = resolvePlan(manifest, mac, opt);
	assert(processPlan.chosen.method == "archive");
	assert(processPlan.chosen.arch == "x86_64");
	assert(nativePlan.chosen.sha256 != processPlan.chosen.sha256);
}

unittest
{
	ResolveInput input;
	input.manifestPath = fixture("missing-hash.manifest.json");
	input.descriptorPath = fixture("windows.descriptor.json");
	assertThrown!PlatonicException(resolveFromFiles(input));

	input.allowUnsignedDev = true;
	// Sidecar is present, so trust is sidecar-verified; the flag only relaxes the missing entry hash.
	auto plan = resolveFromFiles(input);
	assert(plan.chosen.method == "winget");
	assert(plan.chosen.verification == verifySidecar);
}

unittest
{
	auto dir = buildPath(tempDir, "platonic-protocol-tests");
	mkdirRecurse(dir);
	auto unsigned = buildPath(dir, "unsigned.manifest.json");
	write(unsigned, readText(exampleManifest()));

	ResolveInput input;
	input.manifestPath = unsigned;
	input.descriptorPath = fixture("windows.descriptor.json");
	assertThrown!PlatonicException(resolveFromFiles(input));

	input.allowUnsignedDev = true;
	auto plan = resolveFromFiles(input);
	assert(plan.chosen.verification == verifyUnsignedDev);

	auto digest = fileSha256Normalized(unsigned);
	input.allowUnsignedDev = false;
	input.pin = "sha256:" ~ digest;
	auto pinned = resolveFromFiles(input);
	assert(pinned.chosen.verification == verifyPin);

	input.pin = "sha256:" ~ replicateHash();
	assertThrown!PlatonicException(resolveFromFiles(input));
}

private string replicateHash()
{
	// 64-character but wrong digest
	string s;
	foreach (_; 0 .. 64)
		s ~= "0";
	return s;
}

unittest
{
	auto host = urlHost("https://evil.example/foo.zip");
	assert(host == "evil.example");
	auto manifest = parseManifest(readText(exampleManifest()));
	manifest.entries[2].url = "https://evil.example/devcentr.zip";
	auto win = loadFixture("windows.descriptor.json");
	// drop package managers so the archive entry is chosen
	win.packageManagers = [];
	ResolveOptions opt;
	opt.preferArch = preferArchNative;
	opt.verification = verifySidecar;
	assertThrown!PlatonicException(resolvePlan(manifest, win, opt));
}
