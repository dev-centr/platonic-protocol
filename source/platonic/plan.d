module platonic.plan;

import std.array : appender, join;
import std.string : wrap;

import platonic.jsonio : planToJson;
import platonic.types;
import platonic.resolve : suggestedCommand;

string formatPlan(const ref InstallPlan plan)
{
	auto ap = appender!string();
	ap.put("Install plan for ");
	ap.put(plan.name);
	if (plan.version_.length)
	{
		ap.put(" ");
		ap.put(plan.version_);
	}
	if (plan.purl.length)
	{
		ap.put(" (");
		ap.put(plan.purl);
		ap.put(")");
	}
	ap.put("\n\n");
	ap.put("Chosen method : ");
	ap.put(plan.chosen.method);
	if (plan.chosen.id.length)
	{
		ap.put(" (");
		ap.put(plan.chosen.id);
		ap.put(")");
	}
	ap.put("\n");
	if (plan.chosen.url.length)
	{
		ap.put("URL           : ");
		ap.put(plan.chosen.url);
		ap.put("\n");
	}
	ap.put("Scope         : ");
	ap.put(plan.chosen.scope_);
	ap.put("\n");
	if (plan.chosen.arch.length || plan.chosen.libc.length)
	{
		ap.put("Target        :");
		if (plan.chosen.arch.length)
		{
			ap.put(" arch=");
			ap.put(plan.chosen.arch);
		}
		if (plan.chosen.libc.length)
		{
			ap.put(" libc=");
			ap.put(plan.chosen.libc);
		}
		ap.put("\n");
	}
	ap.put("Verification  : ");
	ap.put(plan.chosen.verification);
	ap.put(" sha256:");
	ap.put(plan.chosen.sha256);
	ap.put("\n");
	ap.put("Source        : ");
	ap.put(plan.chosen.source);
	ap.put("\n");

	if (plan.alternatives.length)
	{
		ap.put("\nAlternatives\n");
		foreach (alt; plan.alternatives)
		{
			ap.put("  - ");
			ap.put(alt.method);
			if (alt.id.length)
			{
				ap.put(" (");
				ap.put(alt.id);
				ap.put(")");
			}
			if (alt.arch.length)
			{
				ap.put(" arch=");
				ap.put(alt.arch);
			}
			ap.put(" scope=");
			ap.put(alt.scope_);
			ap.put("\n");
		}
	}

	auto cmd = suggestedCommand(plan.chosen);
	if (cmd.length && plan.chosen.method != "archive" && plan.chosen.method != "binary"
			&& plan.chosen.method != "dmg" && plan.chosen.method != "zip" && plan.chosen.method != "tarball")
	{
		ap.put("\nSuggested command (not run):\n  ");
		ap.put(cmd.join(" "));
		ap.put("\n");
	}
	else if (plan.chosen.url.length)
	{
		ap.put("\nSuggested action (not run):\n  download and verify sha256:");
		ap.put(plan.chosen.sha256);
		ap.put("\n  from ");
		ap.put(plan.chosen.url);
		ap.put("\n");
	}

	ap.put("\nThis plan is not executed. Review it, then hand it to Install Coordinator or run the command yourself.\n");
	return ap.data;
}

string formatPlanJson(const ref InstallPlan plan)
{
	return planToJson(plan);
}
