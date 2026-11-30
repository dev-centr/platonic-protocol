module platonic.cli;

import std.file : exists;
import std.stdio : stderr, writeln, write;
import std.string : startsWith, toLower;
import std.uni : sicmp;

import platonic.config : defaultConfigPath;
import platonic.describe : describeHost, describeHuman;
import platonic.jsonio : descriptorToJson;
import platonic.plan : formatPlan, formatPlanJson;
import platonic.resolve : ResolveInput, resolveFromFiles;
import platonic.types;
import platonic.versioninfo : platonicVersion;

int run(string[] args)
{
	if (args.length < 2)
		throw new UsageException("missing command. Run `platonic ?` for usage.");

	auto cmd = args[1].toLower();
	auto rest = args.length > 2 ? args[2 .. $] : [];

	if (cmd == "--version" || cmd == "-v" || cmd == "version")
	{
		writeln("platonic ", platonicVersion);
		return 0;
	}
	if (cmd == "describe")
		return cmdDescribe(rest);
	if (cmd == "resolve")
		return cmdResolve(rest);

	throw new UsageException("unknown command '" ~ args[1] ~ "'. Run `platonic ?` for usage.");
}

private int cmdDescribe(string[] args)
{
	bool asJson;
	string configPath;
	parseFlags(args, (string name, string value) {
		if (name == "json")
		{
			asJson = true;
			return;
		}
		if (name == "config")
		{
			if (value.length == 0)
				throw new UsageException("describe --config requires a path");
			configPath = value;
			return;
		}
		throw new UsageException("unknown describe option --" ~ name);
	}, (string positional) {
		throw new UsageException("describe does not take a positional argument: " ~ positional);
	});

	auto used = configPath.length ? configPath : defaultConfigPath();
	auto d = describeHost(configPath.length ? configPath : used);
	if (asJson)
		write(descriptorToJson(d));
	else
		write(describeHuman(d, exists(used) ? used : ""));
	return 0;
}

private int cmdResolve(string[] args)
{
	ResolveInput input;
	inputJson = false;
	string manifest;
	parseFlags(args, (string name, string value) {
		switch (name)
		{
		case "json":
			inputJson = true;
			break;
		case "descriptor":
			if (value.length == 0)
				throw new UsageException("resolve --descriptor requires a path");
			input.descriptorPath = value;
			break;
		case "config":
			if (value.length == 0)
				throw new UsageException("resolve --config requires a path");
			input.configPath = value;
			break;
		case "prefer-arch":
			if (value.length == 0)
				throw new UsageException("resolve --prefer-arch requires native or process");
			input.preferArch = value;
			break;
		case "pin":
			if (value.length == 0)
				throw new UsageException("resolve --pin requires sha256:<hex>");
			input.pin = value;
			break;
		case "allow-unsigned-dev":
			input.allowUnsignedDev = true;
			break;
		default:
			throw new UsageException("unknown resolve option --" ~ name);
		}
	}, (string positional) {
		if (manifest.length)
			throw new UsageException("resolve takes a single manifest path");
		manifest = positional;
	});
	input.manifestPath = manifest;
	if (input.manifestPath.length == 0)
		throw new UsageException("resolve requires a manifest path. Try `platonic resolve examples/devcentr.manifest.json`.");
	if (!exists(input.manifestPath))
		throw new PlatonicException("manifest not found: " ~ input.manifestPath);
	if (input.descriptorPath.length && !exists(input.descriptorPath))
		throw new PlatonicException("descriptor not found: " ~ input.descriptorPath);

	auto plan = resolveFromFiles(input);
	if (input.allowUnsignedDev && plan.chosen.verification == "unsigned-dev")
		stderr.writeln("warning: resolved an unverified manifest because --allow-unsigned-dev was passed. Do not use this plan in production.");

	if (inputJson)
		write(formatPlanJson(plan));
	else
		write(formatPlan(plan));
	return 0;
}

private bool inputJson;

private void parseFlags(string[] args, void delegate(string name, string value) onFlag, void delegate(string positional) onPos)
{
	for (size_t i = 0; i < args.length; i++)
	{
		auto a = args[i];
		if (a == "--")
		{
			foreach (p; args[i + 1 .. $])
				onPos(p);
			return;
		}
		if (a.startsWith("--"))
		{
			auto body = a[2 .. $];
			auto eq = body.indexOfEq();
			string name, value;
			if (eq >= 0)
			{
				name = body[0 .. eq];
				value = body[eq + 1 .. $];
			}
			else
			{
				name = body;
				if (flagTakesValue(name) && i + 1 < args.length && !args[i + 1].startsWith("-"))
				{
					value = args[++i];
				}
			}
			onFlag(name, value);
			continue;
		}
		if (a.startsWith("-") && a.length > 1 && a != "-")
			throw new UsageException("unknown short option " ~ a ~ ". Use long options such as --json.");
		onPos(a);
	}
}

private ptrdiff_t indexOfEq(string s)
{
	foreach (i, c; s)
	{
		if (c == '=')
			return cast(ptrdiff_t) i;
	}
	return -1;
}

private bool flagTakesValue(string name)
{
	switch (name)
	{
	case "config":
	case "descriptor":
	case "prefer-arch":
	case "pin":
		return true;
	default:
		return false;
	}
}
