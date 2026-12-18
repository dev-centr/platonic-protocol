module app;

import std.stdio : stderr, writeln;

import prohelp.config : InterceptConfig;
import prohelp.intercept : intercept, interceptHelp;

import platonic.cli : run;
import platonic.types : PlatonicException, UsageException;

private immutable string embeddedHelpKdl = import("help.kdl");

int main(string[] args)
{
	auto helpCfg = InterceptConfig.fromContent(embeddedHelpKdl, "help.kdl");
	if (args.length < 2)
	{
		intercept([args[0], "-help"], helpCfg);
		return 0;
	}
	auto helpResult = interceptHelp(args, helpCfg);
	if (helpResult.consumed)
		return helpResult.exitCode;

	try
	{
		return run(args);
	}
	catch (UsageException e)
	{
		stderr.writeln("platonic: ", e.msg);
		return 2;
	}
	catch (PlatonicException e)
	{
		stderr.writeln("platonic: ", e.msg);
		return 1;
	}
	catch (Exception e)
	{
		stderr.writeln("platonic: ", e.msg);
		return 1;
	}
}
