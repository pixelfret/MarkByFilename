-- Mark Photos by Filename - Lightroom Classic plug-in
return {
	LrSdkVersion = 10.0,
	LrSdkMinimumVersion = 6.0,
	LrToolkitIdentifier = 'nl.claude.markphotosbyfilename',
	LrPluginName = "Mark Photos by Filename",
	LrLibraryMenuItems = {
		{ title = "Mark photos by filename...", file = "MarkByFilename.lua" },
	},
	VERSION = { major = 1, minor = 0, revision = 0 },
}
