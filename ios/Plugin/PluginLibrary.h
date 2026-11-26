// plugin.togohq's iOS entry point: `require "plugin.togohq"` calls this.

#ifndef _PluginLibrary_H__
#define _PluginLibrary_H__

#include <CoronaLua.h>
#include <CoronaMacros.h>

CORONA_EXPORT int luaopen_plugin_togohq( lua_State *L );

#endif // _PluginLibrary_H__
