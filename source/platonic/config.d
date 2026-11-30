module platonic.config;

import std.algorithm : canFind;
import std.array : array;
import std.file : exists, readText;
import std.json : JSONType, parseJSON;
import std.path : buildPath;
import std.process : environment;

import platonic.types;

/// Default owner preference file (may not exist).
string defaultConfigPath()
{
	version (Windows)
	{
		auto root = environment.get("LOCALAPPDATA", "");
		if (root.length == 0)
			root = buildPath(environment.get("USERPROFILE", "."), "AppData", "Local");
		return buildPath(root, "DevCentr", "Platonic", "config.json");
	}
	else
	{
		auto xdg = environment.get("XDG_CONFIG_HOME", "");
		if (xdg.length)
			return buildPath(xdg, "platonic", "config.json");
		auto home = environment.get("HOME", ".");
		return buildPath(home, ".config", "platonic", "config.json");
	}
}

/// Built-in fallback order when the owner has not set a preference file.
string[] fallbackManagerOrder(string osFamily)
{
	switch (osFamily)
	{
	case "windows":
		return ["winget", "scoop", "choco", "brew", "flatpak", "nix"];
	case "macos":
		return ["brew", "nix", "pkg", "pacman"];
	case "linux":
		return ["flatpak", "snap", "apt", "dnf", "yum", "zypper", "pacman", "apk", "nix", "brew"];
	case "freebsd":
		return ["pkg", "nix", "brew"];
	default:
		return ["flatpak", "brew", "nix", "apt", "dnf", "pacman", "apk", "winget", "scoop", "choco", "pkg"];
	}
}

string[] loadPreferenceOrder(string configPath)
{
	if (configPath.length == 0 || !exists(configPath))
		return [];
	auto root = parseJSON(readText(configPath));
	if (root.type != JSONType.object)
		throw new PlatonicException("preference file must be a JSON object: " ~ configPath);
	if ("packageManagers" !in root)
		return [];
	if (root["packageManagers"].type != JSONType.array)
		throw new PlatonicException("preference file packageManagers must be an array of strings: " ~ configPath);
	string[] ids;
	foreach (item; root["packageManagers"].array)
	{
		if (item.type != JSONType.string)
			throw new PlatonicException("preference file packageManagers must be an array of strings: " ~ configPath);
		auto id = item.str;
		if (id.length && !ids.canFind(id))
			ids ~= id;
	}
	return ids;
}

/// Sort detected managers: owner preference first, then the family fallback, then any remainder in detection order.
PackageManager[] applyPreference(PackageManager[] detected, const(string)[] preferred, string osFamily)
{
	PackageManager[] outArr;
	bool[string] taken;

	void take(string id)
	{
		if (id in taken)
			return;
		foreach (pm; detected)
		{
			if (pm.id == id)
			{
				outArr ~= pm;
				taken[id] = true;
				return;
			}
		}
	}

	foreach (id; preferred)
		take(id);
	foreach (id; fallbackManagerOrder(osFamily))
		take(id);
	foreach (pm; detected)
	{
		if (pm.id !in taken)
		{
			outArr ~= pm;
			taken[pm.id] = true;
		}
	}
	return outArr;
}
