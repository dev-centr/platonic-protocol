module platonic.types;

enum string descriptorVersionCurrent = "0.1";
enum string manifestVersionCurrent = "0.1";
enum string planVersionCurrent = "0.1";

enum string scopePerUser = "perUser";
enum string scopePerMachine = "perMachine";

enum string scopeAllowed = "allowed";
enum string scopeNeedsElevation = "needs-elevation";
enum string scopeDenied = "denied";

enum string preferArchNative = "native";
enum string preferArchProcess = "process";

struct OsInfo
{
	string family;
	string id;
	string[] idLike;
	string version_;
}

struct ArchInfo
{
	string native;
	string process;
}

struct LibcInfo
{
	string family;
	string version_;
}

struct PackageManager
{
	string id;
	string[] scopes;
}

struct ScopeInfo
{
	string perUser = scopeAllowed;
	string perMachine = scopeNeedsElevation;
}

struct ContextInfo
{
	bool wsl;
	bool container;
}

struct PlatformDescriptor
{
	string descriptorVersion = descriptorVersionCurrent;
	OsInfo os;
	ArchInfo arch;
	LibcInfo libc;
	PackageManager[] packageManagers;
	ScopeInfo scopes;
	ContextInfo context;
}

struct OsRequirement
{
	string family;
	string id;
	string[] idLike;
}

struct ManifestEntry
{
	string method;
	string id;
	string url;
	OsRequirement os;
	string arch;
	string libc;
	string[] scopes;
	string sha256;
	string version_;
}

struct Publisher
{
	string name;
	string homepage;
}

struct ResolutionManifest
{
	string manifestVersion = manifestVersionCurrent;
	string purl;
	string name;
	string version_;
	string description;
	Publisher publisher;
	string[] trustedHosts;
	ManifestEntry[] entries;
}

struct ChosenMethod
{
	string method;
	string id;
	string url;
	string scope_;
	string sha256;
	string source;
	string arch;
	string libc;
	string verification;
}

struct CoordinatorStep
{
	string kind;
	string[] argv;
	string url;
	string sha256;
}

struct CoordinatorJob
{
	string displayName;
	string publisher;
	string version_;
	string scope_;
	bool termsAccepted;
	CoordinatorStep[] steps;
}

struct InstallPlan
{
	string planVersion = planVersionCurrent;
	string purl;
	string name;
	string version_;
	ChosenMethod chosen;
	ChosenMethod[] alternatives;
	CoordinatorJob installCoordinator;
	bool executed;
}

struct ResolveOptions
{
	string preferArch = preferArchNative;
	string manifestSource;
	string verification;
	bool allowUnsignedDev;
}

class PlatonicException : Exception
{
	this(string msg, string file = __FILE__, size_t line = __LINE__)
	{
		super(msg, file, line);
	}
}

class UsageException : PlatonicException
{
	this(string msg, string file = __FILE__, size_t line = __LINE__)
	{
		super(msg, file, line);
	}
}
