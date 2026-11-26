-- plugin.togohq for iOS: one static library with the Togo iOS SDK, its Swift
-- adapter and the Lua bridge inside. usesSwift links the Swift runtime, which
-- the SDK needs; nothing else is linked.
local metadata =
{
	plugin =
	{
		format = 'staticLibrary',
		staticLibs = { 'plugin_togohq', },
		frameworks = {},
		frameworksOptional = {},
		usesSwift = true,
	},
}

return metadata
