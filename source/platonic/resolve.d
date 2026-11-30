module platonic.resolve;

import std.algorithm : canFind;
import std.file : readText;
import std.string : strip, toLower;
import std.uni : sicmp;

import platonic.describe : describeHost;
import platonic.jsonio : parseDescriptor, parseManifest;
import platonic.types;
import platonic.util : isSha256Hex, normalizeArch, urlHost;
import platonic.verify;

struct ResolveInput
{
	string manifestPath;
	string descriptorPath;
	string configPath;
	string preferArch = preferArchNative;
	string pin;
	bool allowUnsignedDev;
}

InstallPlan resolveFromFiles(const ResolveInput input)
{
	if (input.manifestPath.length == 0)
		throw new UsageException("resolve requires a manifest path");

	auto prefer = input.preferArch.length ? input.preferArch : preferArchNative;
	if (sicmp(prefer, preferArchNative) != 0 && sicmp(prefer, preferArchProcess) != 0)
		throw new UsageException("--prefer-arch must be native or process");

	auto trust = verifyManifestFile(input.manifestPath, input.pin, input.allowUnsignedDev);
	if (!trust.ok)
		throw new PlatonicException(trust.detail);

	auto manifest = parseManifest(readText(input.manifestPath));
	requireEntryHashes(manifest, input.allowUnsignedDev);

	PlatformDescriptor descriptor;
	if (input.descriptorPath.length)
		descriptor = parseDescriptor(readText(input.descriptorPath));
	else
		descriptor = describeHost(input.configPath);

	ResolveOptions opt;
	opt.preferArch = prefer.toLower();
	opt.manifestSource = input.manifestPath;
	opt.verification = trust.mode;
	opt.allowUnsignedDev = input.allowUnsignedDev;
	return resolvePlan(manifest, descriptor, opt);
}

InstallPlan resolvePlan(ResolutionManifest manifest, PlatformDescriptor descriptor, ResolveOptions opt)
{
	if (sicmp(opt.preferArch, preferArchNative) != 0 && sicmp(opt.preferArch, preferArchProcess) != 0)
		throw new UsageException("--prefer-arch must be native or process");

	auto matches = compatibleEntries(manifest, descriptor, opt.preferArch);
	if (matches.length == 0)
		throw new PlatonicException(noMatchMessage(manifest, descriptor, opt.preferArch));

	auto ranked = rankEntries(matches, descriptor);
	auto chosenEntry = ranked[0];
	requireTrustedHosts(manifest, chosenEntry);
	foreach (alt; ranked[1 .. $])
		requireTrustedHosts(manifest, alt);

	InstallPlan plan;
	plan.planVersion = planVersionCurrent;
	plan.purl = manifest.purl;
	plan.name = manifest.name;
	plan.version_ = manifest.version_;
	plan.executed = false;
	plan.chosen = toChosen(chosenEntry, descriptor, opt);
	foreach (alt; ranked[1 .. $])
		plan.alternatives ~= toChosen(alt, descriptor, opt);
	plan.installCoordinator = buildCoordinatorJob(manifest, plan.chosen);
	return plan;
}

ManifestEntry[] compatibleEntries(ResolutionManifest manifest, PlatformDescriptor descriptor, string preferArch)
{
	ManifestEntry[] outArr;
	foreach (entry; manifest.entries)
	{
		if (entryMatches(entry, descriptor, preferArch))
			outArr ~= entry;
	}
	return outArr;
}

bool entryMatches(const ManifestEntry entry, PlatformDescriptor descriptor, string preferArch)
{
	if (sicmp(entry.os.family, descriptor.os.family) != 0)
		return false;
	if (entry.os.id.length && !osIdMatches(entry.os, descriptor.os))
		return false;
	if (entry.os.id.length == 0 && entry.os.idLike.length && !descriptorIdInEntryLike(entry.os, descriptor.os))
		return false;
	if (isPackageMethod(entry.method) && !hasManager(descriptor, entry.method))
		return false;

	if (entry.arch.length)
	{
		auto wanted = wantedArch(descriptor, preferArch);
		if (normalizeArch(entry.arch) != wanted)
			return false;
	}
	if (entry.libc.length && sicmp(entry.libc, descriptor.libc.family) != 0)
		return false;
	if (entry.scopes.length == 0)
		return false;
	return pickScope(entry, descriptor).length > 0;
}

private bool osIdMatches(const ref OsRequirement req, const ref OsInfo os)
{
	if (req.id.length == 0)
		return true;
	if (sicmp(req.id, os.id) == 0)
		return true;
	foreach (like; os.idLike)
	{
		if (sicmp(req.id, like) == 0)
			return true;
	}
	return false;
}

private bool descriptorIdInEntryLike(const ref OsRequirement req, const ref OsInfo os)
{
	foreach (like; req.idLike)
	{
		if (sicmp(like, os.id) == 0)
			return true;
		foreach (dlike; os.idLike)
		{
			if (sicmp(like, dlike) == 0)
				return true;
		}
	}
	return false;
}

private bool idLikeOverlap(const ref OsRequirement req, const ref OsInfo os)
{
	return descriptorIdInEntryLike(req, os);
}

string wantedArch(PlatformDescriptor descriptor, string preferArch)
{
	if (sicmp(preferArch, preferArchProcess) == 0)
		return normalizeArch(descriptor.arch.process);
	return normalizeArch(descriptor.arch.native);
}

string pickScope(const ManifestEntry entry, PlatformDescriptor descriptor)
{
	foreach (candidate; [scopePerUser, scopePerMachine])
	{
		if (!entry.scopes.canFind(candidate))
			continue;
		auto state = candidate == scopePerUser ? descriptor.scopes.perUser : descriptor.scopes.perMachine;
		if (state == scopeDenied)
			continue;
		return candidate;
	}
	return "";
}

/// Package-manager methods first, in the owner's detected preference order, then archive/binary methods.
ManifestEntry[] rankEntries(ManifestEntry[] entries, PlatformDescriptor descriptor)
{
	ManifestEntry[] ranked;
	bool[] used = new bool[entries.length];

	void takeIf(bool delegate(const ref ManifestEntry) pred)
	{
		foreach (i, ref entry; entries)
		{
			if (used[i])
				continue;
			if (pred(entry))
			{
				ranked ~= entry;
				used[i] = true;
			}
		}
	}

	foreach (pm; descriptor.packageManagers)
		takeIf((const ref ManifestEntry e) { return sicmp(e.method, pm.id) == 0; });

	takeIf((const ref ManifestEntry e) { return isPackageMethod(e.method); });
	takeIf((const ref ManifestEntry e) { return true; });
	return ranked;
}

bool isPackageMethod(string method)
{
	auto m = method.toLower();
	foreach (id; [
		"winget", "scoop", "choco", "brew", "flatpak", "snap", "apt", "dnf",
		"yum", "zypper", "pacman", "apk", "nix", "pkg"
	])
	{
		if (m == id)
			return true;
	}
	return false;
}

bool hasManager(PlatformDescriptor descriptor, string method)
{
	foreach (pm; descriptor.packageManagers)
	{
		if (sicmp(pm.id, method) == 0)
			return true;
	}
	return false;
}

private ChosenMethod toChosen(const ManifestEntry entry, PlatformDescriptor descriptor, ResolveOptions opt)
{
	ChosenMethod c;
	c.method = entry.method;
	c.id = entry.id;
	c.url = entry.url;
	c.scope_ = pickScope(entry, descriptor);
	c.sha256 = entry.sha256.strip().toLower();
	c.source = opt.manifestSource.length ? opt.manifestSource : "manifest";
	c.arch = entry.arch.length ? normalizeArch(entry.arch) : wantedArch(descriptor, opt.preferArch);
	c.libc = entry.libc.length ? entry.libc : descriptor.libc.family;
	c.verification = opt.verification;
	return c;
}

private CoordinatorJob buildCoordinatorJob(ResolutionManifest manifest, const ChosenMethod chosen)
{
	CoordinatorJob job;
	job.displayName = manifest.name;
	job.publisher = manifest.publisher.name;
	job.version_ = manifest.version_;
	job.scope_ = chosen.scope_;
	job.termsAccepted = false;
	job.steps = coordinatorSteps(chosen);
	return job;
}

CoordinatorStep[] coordinatorSteps(const ChosenMethod chosen)
{
	CoordinatorStep step;
	auto method = chosen.method.toLower();
	if (method == "archive" || method == "binary" || method == "dmg" || method == "zip" || method == "tarball")
	{
		step.kind = "download";
		step.url = chosen.url;
		step.sha256 = chosen.sha256;
		return [step];
	}

	step.kind = "shell";
	step.argv = suggestedCommand(chosen);
	return [step];
}

string[] suggestedCommand(const ChosenMethod chosen)
{
	auto method = chosen.method.toLower();
	auto id = chosen.id;
	switch (method)
	{
	case "winget":
		return ["winget", "install", "--id", id, "--scope", chosen.scope_ == scopePerMachine ? "machine" : "user"];
	case "scoop":
		return ["scoop", "install", id];
	case "choco":
		return ["choco", "install", id, "-y"];
	case "brew":
		return ["brew", "install", id];
	case "flatpak":
		return [
			"flatpak", "install", chosen.scope_ == scopePerMachine ? "--system" : "--user", "-y", id
		];
	case "apt":
		return ["apt", "install", "-y", id];
	case "dnf":
		return ["dnf", "install", "-y", id];
	case "yum":
		return ["yum", "install", "-y", id];
	case "zypper":
		return ["zypper", "install", "-y", id];
	case "pacman":
		return ["pacman", "-S", "--noconfirm", id];
	case "apk":
		return ["apk", "add", id];
	case "nix":
		return ["nix", "profile", "install", id];
	case "snap":
		return ["snap", "install", id];
	case "pkg":
		return ["pkg", "install", "-y", id];
	default:
		if (chosen.url.length)
			return ["# download", chosen.url];
		return [chosen.method, "install", id];
	}
}

private string noMatchMessage(ResolutionManifest manifest, PlatformDescriptor descriptor, string preferArch)
{
	return "no manifest entry for " ~ manifest.name ~ " matches this descriptor ("
		~ descriptor.os.family ~ " " ~ descriptor.os.id
		~ ", arch." ~ preferArch ~ "=" ~ wantedArch(descriptor, preferArch)
		~ ", libc=" ~ descriptor.libc.family ~ ")";
}
