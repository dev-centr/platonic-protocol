module platonic.jsonio;

import std.array : appender, array;
import std.conv : to;
import std.json : JSONType, JSONValue, parseJSON;
import std.string : strip;

import platonic.types;
import platonic.util : jsonEscape;

private string reqStr(ref JSONValue obj, string key, string ctx)
{
	if (key !in obj)
		throw new PlatonicException(ctx ~ " is missing required field \"" ~ key ~ "\"");
	if (obj[key].type != JSONType.string)
		throw new PlatonicException(ctx ~ " field \"" ~ key ~ "\" must be a string");
	return obj[key].str;
}

private string optStr(ref JSONValue obj, string key, string def = "")
{
	if (key !in obj || obj[key].type == JSONType.null_)
		return def;
	if (obj[key].type != JSONType.string)
		throw new PlatonicException("field \"" ~ key ~ "\" must be a string");
	return obj[key].str;
}

private bool reqBool(ref JSONValue obj, string key, string ctx)
{
	if (key !in obj)
		throw new PlatonicException(ctx ~ " is missing required field \"" ~ key ~ "\"");
	if (obj[key].type != JSONType.true_ && obj[key].type != JSONType.false_)
		throw new PlatonicException(ctx ~ " field \"" ~ key ~ "\" must be a boolean");
	return obj[key].type == JSONType.true_;
}

private string[] optStrArray(ref JSONValue obj, string key)
{
	if (key !in obj || obj[key].type == JSONType.null_)
		return [];
	if (obj[key].type != JSONType.array)
		throw new PlatonicException("field \"" ~ key ~ "\" must be an array of strings");
	string[] outArr;
	foreach (item; obj[key].array)
	{
		if (item.type != JSONType.string)
			throw new PlatonicException("field \"" ~ key ~ "\" must be an array of strings");
		outArr ~= item.str;
	}
	return outArr;
}

private JSONValue reqObj(ref JSONValue obj, string key, string ctx)
{
	if (key !in obj || obj[key].type != JSONType.object)
		throw new PlatonicException(ctx ~ " is missing object field \"" ~ key ~ "\"");
	return obj[key];
}

PlatformDescriptor parseDescriptor(string jsonText)
{
	auto root = parseJSON(jsonText);
	if (root.type != JSONType.object)
		throw new PlatonicException("descriptor must be a JSON object");
	PlatformDescriptor d;
	d.descriptorVersion = reqStr(root, "descriptorVersion", "descriptor");
	if (d.descriptorVersion != descriptorVersionCurrent)
		throw new PlatonicException("unsupported descriptorVersion \"" ~ d.descriptorVersion ~ "\" (expected " ~ descriptorVersionCurrent ~ ")");

	auto os = reqObj(root, "os", "descriptor");
	d.os.family = reqStr(os, "family", "os");
	d.os.id = reqStr(os, "id", "os");
	d.os.idLike = optStrArray(os, "idLike");
	d.os.version_ = optStr(os, "version");

	auto arch = reqObj(root, "arch", "descriptor");
	d.arch.native = reqStr(arch, "native", "arch");
	d.arch.process = reqStr(arch, "process", "arch");

	auto libc = reqObj(root, "libc", "descriptor");
	d.libc.family = reqStr(libc, "family", "libc");
	d.libc.version_ = optStr(libc, "version");

	if ("packageManagers" !in root || root["packageManagers"].type != JSONType.array)
		throw new PlatonicException("descriptor is missing array field \"packageManagers\"");
	foreach (item; root["packageManagers"].array)
	{
		if (item.type != JSONType.object)
			throw new PlatonicException("packageManagers entries must be objects");
		PackageManager pm;
		pm.id = reqStr(item, "id", "packageManager");
		pm.scopes = optStrArray(item, "scopes");
		d.packageManagers ~= pm;
	}

	auto scopes = reqObj(root, "scopes", "descriptor");
	d.scopes.perUser = reqStr(scopes, "perUser", "scopes");
	d.scopes.perMachine = reqStr(scopes, "perMachine", "scopes");

	auto ctx = reqObj(root, "context", "descriptor");
	d.context.wsl = reqBool(ctx, "wsl", "context");
	d.context.container = reqBool(ctx, "container", "context");
	return d;
}

ResolutionManifest parseManifest(string jsonText)
{
	auto root = parseJSON(jsonText);
	if (root.type != JSONType.object)
		throw new PlatonicException("manifest must be a JSON object");
	ResolutionManifest m;
	m.manifestVersion = reqStr(root, "manifestVersion", "manifest");
	if (m.manifestVersion != manifestVersionCurrent)
		throw new PlatonicException("unsupported manifestVersion \"" ~ m.manifestVersion ~ "\" (expected " ~ manifestVersionCurrent ~ ")");
	m.purl = reqStr(root, "purl", "manifest");
	if (!m.purl.startsWithPkg())
		throw new PlatonicException("manifest purl must start with \"pkg:\"");
	m.name = reqStr(root, "name", "manifest");
	m.version_ = reqStr(root, "version", "manifest");
	m.description = optStr(root, "description");
	if ("publisher" in root && root["publisher"].type == JSONType.object)
	{
		auto pub = root["publisher"];
		m.publisher.name = optStr(pub, "name");
		m.publisher.homepage = optStr(pub, "homepage");
	}
	m.trustedHosts = optStrArray(root, "trustedHosts");
	if ("entries" !in root || root["entries"].type != JSONType.array)
		throw new PlatonicException("manifest is missing array field \"entries\"");
	foreach (i, item; root["entries"].array)
	{
		if (item.type != JSONType.object)
			throw new PlatonicException("manifest entries must be objects");
		auto ctx = "entries[" ~ i.to!string ~ "]";
		ManifestEntry e;
		e.method = reqStr(item, "method", ctx);
		e.id = optStr(item, "id");
		e.url = optStr(item, "url");
		auto os = reqObj(item, "os", ctx);
		e.os.family = reqStr(os, "family", ctx ~ ".os");
		e.os.id = optStr(os, "id");
		e.os.idLike = optStrArray(os, "idLike");
		e.arch = optStr(item, "arch");
		e.libc = optStr(item, "libc");
		e.scopes = optStrArray(item, "scopes");
		e.sha256 = optStr(item, "sha256");
		e.version_ = optStr(item, "version");
		m.entries ~= e;
	}
	if (m.entries.length == 0)
		throw new PlatonicException("manifest has no entries");
	return m;
}

private bool startsWithPkg(string s)
{
	import std.algorithm : startsWith;
	return s.startsWith("pkg:");
}

InstallPlan parsePlan(string jsonText)
{
	auto root = parseJSON(jsonText);
	if (root.type != JSONType.object)
		throw new PlatonicException("plan must be a JSON object");
	InstallPlan p;
	p.planVersion = reqStr(root, "planVersion", "plan");
	p.purl = reqStr(root, "purl", "plan");
	p.name = reqStr(root, "name", "plan");
	p.version_ = reqStr(root, "version", "plan");
	p.executed = "executed" in root && root["executed"].type == JSONType.true_;
	if ("chosen" in root && root["chosen"].type == JSONType.object)
		p.chosen = parseChosen(root["chosen"]);
	if ("alternatives" in root && root["alternatives"].type == JSONType.array)
	{
		foreach (item; root["alternatives"].array)
			p.alternatives ~= parseChosen(item);
	}
	return p;
}

private ChosenMethod parseChosen(JSONValue obj)
{
	ChosenMethod c;
	c.method = optStr(obj, "method");
	c.id = optStr(obj, "id");
	c.url = optStr(obj, "url");
	c.scope_ = optStr(obj, "scope");
	c.sha256 = optStr(obj, "sha256");
	c.source = optStr(obj, "source");
	c.arch = optStr(obj, "arch");
	c.libc = optStr(obj, "libc");
	c.verification = optStr(obj, "verification");
	return c;
}

private struct JsonWriter
{
	import std.array : Appender, appender;

	Appender!string ap;
	int level;
	bool[] commas;

	void pad()
	{
		foreach (_; 0 .. level)
			ap.put('\t');
	}

	void commaNl()
	{
		if (commas.length && commas[$ - 1])
			ap.put(',');
		if (commas.length)
			commas[$ - 1] = true;
		ap.put('\n');
		pad();
	}

	void startObj()
	{
		ap.put('{');
		level++;
		commas ~= false;
	}

	void endObj()
	{
		level--;
		ap.put('\n');
		pad();
		ap.put('}');
		if (commas.length)
			commas.length = commas.length - 1;
	}

	void startArr()
	{
		ap.put('[');
		level++;
		commas ~= false;
	}

	void endArr()
	{
		level--;
		ap.put('\n');
		pad();
		ap.put(']');
		if (commas.length)
			commas.length = commas.length - 1;
	}

	void key(string k)
	{
		commaNl();
		ap.put('"');
		ap.put(jsonEscape(k));
		ap.put("\": ");
	}

	void val(string s)
	{
		ap.put('"');
		ap.put(jsonEscape(s));
		ap.put('"');
	}

	void val(bool b)
	{
		ap.put(b ? "true" : "false");
	}

	void raw(string s)
	{
		ap.put(s);
	}

	string data()
	{
		return ap.data;
	}
}

string descriptorToJson(const ref PlatformDescriptor d)
{
	JsonWriter w;
	w.ap = appender!string();
	writeDescriptor(w, d);
	w.ap.put('\n');
	return w.data;
}

private void writeDescriptor(ref JsonWriter w, const ref PlatformDescriptor d)
{
	w.startObj();
	w.key("descriptorVersion");
	w.val(d.descriptorVersion);
	w.key("os");
	w.startObj();
	w.key("family");
	w.val(d.os.family);
	w.key("id");
	w.val(d.os.id);
	w.key("idLike");
	w.startArr();
	foreach (id; d.os.idLike)
	{
		w.commaNl();
		w.val(id);
	}
	w.endArr();
	w.key("version");
	w.val(d.os.version_);
	w.endObj();
	w.key("arch");
	w.startObj();
	w.key("native");
	w.val(d.arch.native);
	w.key("process");
	w.val(d.arch.process);
	w.endObj();
	w.key("libc");
	w.startObj();
	w.key("family");
	w.val(d.libc.family);
	w.key("version");
	w.val(d.libc.version_);
	w.endObj();
	w.key("packageManagers");
	w.startArr();
	foreach (pm; d.packageManagers)
	{
		w.commaNl();
		w.startObj();
		w.key("id");
		w.val(pm.id);
		w.key("scopes");
		w.startArr();
		foreach (sc; pm.scopes)
		{
			w.commaNl();
			w.val(sc);
		}
		w.endArr();
		w.endObj();
	}
	w.endArr();
	w.key("scopes");
	w.startObj();
	w.key("perUser");
	w.val(d.scopes.perUser);
	w.key("perMachine");
	w.val(d.scopes.perMachine);
	w.endObj();
	w.key("context");
	w.startObj();
	w.key("wsl");
	w.val(d.context.wsl);
	w.key("container");
	w.val(d.context.container);
	w.endObj();
	w.endObj();
}

string planToJson(const ref InstallPlan p)
{
	JsonWriter w;
	w.ap = appender!string();
	w.startObj();
	w.key("planVersion");
	w.val(p.planVersion);
	w.key("purl");
	w.val(p.purl);
	w.key("name");
	w.val(p.name);
	w.key("version");
	w.val(p.version_);
	w.key("chosen");
	writeChosen(w, p.chosen);
	w.key("alternatives");
	w.startArr();
	foreach (alt; p.alternatives)
	{
		w.commaNl();
		writeChosen(w, alt);
	}
	w.endArr();
	w.key("installCoordinator");
	writeCoordinator(w, p.installCoordinator);
	w.key("executed");
	w.val(p.executed);
	w.endObj();
	w.ap.put('\n');
	return w.data;
}

private void writeChosen(ref JsonWriter w, const ref ChosenMethod c)
{
	w.startObj();
	w.key("method");
	w.val(c.method);
	if (c.id.length)
	{
		w.key("id");
		w.val(c.id);
	}
	if (c.url.length)
	{
		w.key("url");
		w.val(c.url);
	}
	w.key("scope");
	w.val(c.scope_);
	if (c.arch.length)
	{
		w.key("arch");
		w.val(c.arch);
	}
	if (c.libc.length)
	{
		w.key("libc");
		w.val(c.libc);
	}
	w.key("sha256");
	w.val(c.sha256);
	w.key("source");
	w.val(c.source);
	w.key("verification");
	w.val(c.verification);
	w.endObj();
}

private void writeCoordinator(ref JsonWriter w, const ref CoordinatorJob job)
{
	w.startObj();
	w.key("displayName");
	w.val(job.displayName);
	if (job.publisher.length)
	{
		w.key("publisher");
		w.val(job.publisher);
	}
	if (job.version_.length)
	{
		w.key("version");
		w.val(job.version_);
	}
	w.key("scope");
	w.val(job.scope_);
	w.key("termsAccepted");
	w.val(job.termsAccepted);
	w.key("steps");
	w.startArr();
	foreach (step; job.steps)
	{
		w.commaNl();
		w.startObj();
		w.key("kind");
		w.val(step.kind);
		if (step.argv.length)
		{
			w.key("argv");
			w.startArr();
			foreach (a; step.argv)
			{
				w.commaNl();
				w.val(a);
			}
			w.endArr();
		}
		if (step.url.length)
		{
			w.key("url");
			w.val(step.url);
		}
		if (step.sha256.length)
		{
			w.key("sha256");
			w.val(step.sha256);
		}
		w.endObj();
	}
	w.endArr();
	w.endObj();
}
