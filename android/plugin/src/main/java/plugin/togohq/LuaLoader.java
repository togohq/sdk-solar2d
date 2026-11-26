// plugin.togohq on Android: the Lua bridge.
//
// `require "plugin.togohq"` loads this class. It builds the native table
// togohq.lua expects — one Java function per call, each turning Lua values into
// Java ones for TogoBridge (over the Togo Android SDK) — then runs the embedded
// togohq.lua with it and returns the module that chunk returns. The Lua API, its
// checks and its callbacks live in togohq.lua, shared with iOS and the
// Simulator; nothing here decides anything.
package plugin.togohq;

import com.ansca.corona.CoronaEnvironment;
import com.ansca.corona.CoronaRuntime;
import com.ansca.corona.CoronaRuntimeListener;
import com.ansca.corona.CoronaRuntimeTask;
import com.ansca.corona.CoronaRuntimeTaskDispatcher;
import com.naef.jnlua.JavaFunction;
import com.naef.jnlua.LuaState;
import com.naef.jnlua.LuaType;
import com.naef.jnlua.NamedJavaFunction;

import java.nio.ByteBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

@SuppressWarnings("unused") // Loaded by Solar2D, by name, through reflection.
public class LuaLoader implements JavaFunction {
    // Lua's LUA_NOREF, which this JNLua does not name.
    private static final int NO_REF = -2;
    // The Lua function togohq.lua handed to setup(), kept in the registry, and the
    // dispatcher that runs it on the Lua thread: the SDK calls back on its own.
    // Both belong to ONE runtime. The process outlives it — Back, then relaunch,
    // gives a new runtime and a new Lua state in the same process — so they are
    // cleared when it exits, and a ref number is never used in a state it was
    // not made in, where it would free a registry slot someone else owns.
    private static volatile int dispatchRef = NO_REF;
    private static volatile CoronaRuntimeTaskDispatcher dispatcher;
    private static boolean listening = false;

    private static synchronized void listenForExit() {
        if (listening) return;
        listening = true;
        CoronaEnvironment.addRuntimeListener(new CoronaRuntimeListener() {
            @Override public void onLoaded(CoronaRuntime runtime) {}
            @Override public void onStarted(CoronaRuntime runtime) {}
            @Override public void onSuspended(CoronaRuntime runtime) {}
            @Override public void onResumed(CoronaRuntime runtime) {}
            // The state is closing with everything in its registry: nothing to unref.
            @Override public void onExiting(CoronaRuntime runtime) {
                dispatcher = null;
                dispatchRef = NO_REF;
            }
        });
    }

    @Override
    public int invoke(LuaState L) {
        listenForExit();
        NamedJavaFunction[] functions = new NamedJavaFunction[] {
            new Fn("setup") { int call(LuaState L) {
                if (dispatchRef != NO_REF) L.unref(LuaState.REGISTRYINDEX, dispatchRef);
                dispatchRef = NO_REF;
                if (L.type(2) == LuaType.FUNCTION) {
                    L.pushValue(2);
                    dispatchRef = L.ref(LuaState.REGISTRYINDEX);
                }
                dispatcher = new CoronaRuntimeTaskDispatcher(L);
                TogoBridge.setup(CoronaEnvironment.getApplicationContext(), map(L, 1), LuaLoader::dispatch);
                return 0;
            }},
            new Fn("track") { int call(LuaState L) {
                TogoBridge.track(string(L, 1), map(L, 2));
                return 0;
            }},
            new Fn("identify") { int call(LuaState L) {
                TogoBridge.identify(string(L, 1));
                return 0;
            }},
            new Fn("setPersonProperties") { int call(LuaState L) {
                TogoBridge.setPersonProperties(map(L, 1));
                return 0;
            }},
            new Fn("reset") { int call(LuaState L) {
                TogoBridge.reset();
                return 0;
            }},
            new Fn("setConsent") { int call(LuaState L) {
                TogoBridge.setConsent(string(L, 1));
                return 0;
            }},
            new Fn("getConsent") { int call(LuaState L) { return push(L, TogoBridge.getConsent()); }},
            new Fn("getAnonymousId") { int call(LuaState L) { return push(L, TogoBridge.getAnonymousId()); }},
            new Fn("getDeviceId") { int call(LuaState L) { return push(L, TogoBridge.getDeviceId()); }},
            new Fn("getSessionId") { int call(LuaState L) { return push(L, TogoBridge.getSessionId()); }},
            new Fn("flush") { int call(LuaState L) {
                TogoBridge.flush((long) L.toNumber(1), LuaLoader::dispatch);
                return 0;
            }},
            new Fn("getExperiment") { int call(LuaState L) {
                TogoBridge.getExperiment(string(L, 1), (long) L.toNumber(2), LuaLoader::dispatch);
                return 0;
            }},
            new Fn("cachedExperiment") { int call(LuaState L) {
                Map<String, Object> result = TogoBridge.cachedExperiment(string(L, 1));
                if (result == null) {
                    L.pushNil();
                } else {
                    L.newTable();
                    setFields(L, result);
                }
                return 1;
            }},
        };
        L.newTable();
        for (NamedJavaFunction function : functions) {
            L.pushJavaFunction(function);
            L.setField(-2, function.getName());
        }
        int nativeTable = L.getTop();
        L.load(TogoLuaSource.SOURCE, "=togohq.lua");
        L.pushValue(nativeTable);
        L.call(1, 1);
        return 1;
    }

    /** An event from the SDK, from any thread, to togohq.lua's dispatch on the Lua thread. */
    private static void dispatch(final Map<String, Object> event) {
        final CoronaRuntimeTaskDispatcher target = dispatcher;
        if (target == null || target.isRuntimeUnavailable()) return;
        target.send(new CoronaRuntimeTask() {
            @Override
            public void executeUsing(CoronaRuntime runtime) {
                LuaState L = runtime.getLuaState();
                // A task queued before its runtime exited, or before a new setup(),
                // reads no ref: the one there may be another state's.
                final int ref = dispatchRef;
                if (L == null || target != dispatcher || ref == NO_REF) return;
                L.rawGet(LuaState.REGISTRYINDEX, ref);
                L.newTable();
                setFields(L, event);
                L.call(1, 0);
            }
        });
    }

    /** A map's strings, numbers, booleans and lists of strings, set on the table on top of the stack. */
    private static void setFields(LuaState L, Map<String, Object> fields) {
        for (Map.Entry<String, Object> entry : fields.entrySet()) {
            Object value = entry.getValue();
            if (value instanceof String) {
                L.pushString((String) value);
            } else if (value instanceof Boolean) {
                L.pushBoolean((Boolean) value);
            } else if (value instanceof Number) {
                L.pushNumber(((Number) value).doubleValue());
            } else if (value instanceof List) {
                L.newTable();
                int i = 1;
                for (Object item : (List<?>) value) {
                    if (item instanceof String) {
                        L.pushString((String) item);
                        L.rawSet(-2, i++);
                    }
                }
            } else {
                continue;
            }
            L.setField(-2, entry.getKey());
        }
    }

    private static int push(LuaState L, String value) {
        if (value == null) L.pushNil(); else L.pushString(value);
        return 1;
    }

    private static String string(LuaState L, int index) {
        String value = L.type(index) == LuaType.STRING ? text(L, index) : null;
        return value == null ? "" : value;
    }

    /**
     * A Lua string as Java text, or null when its bytes are not UTF-8. Never
     * L.toString(): JNLua hands the bytes to NewStringUTF, and the VM aborts
     * the whole app on bytes that are not valid (modified) UTF-8 — a name cut
     * mid-character by string.sub. togohq.lua drops one first; this is what
     * keeps a slip from crashing the game, as PluginLibrary.mm does on iOS.
     */
    private static String text(LuaState L, int index) {
        byte[] bytes = L.toByteArray(index);
        if (bytes == null) return null;
        try {
            return StandardCharsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT)
                .decode(ByteBuffer.wrap(bytes))
                .toString();
        } catch (CharacterCodingException e) {
            return null;
        }
    }

    /** A Lua table as a map with string keys, or an empty one. */
    @SuppressWarnings("unchecked")
    private static Map<String, Object> map(LuaState L, int index) {
        Object value = L.type(index) == LuaType.TABLE ? toObject(L, index) : null;
        return value instanceof Map ? (Map<String, Object>) value : new HashMap<>();
    }

    /** A Lua value as a String, Double, Boolean, List (a table with a first element) or Map. */
    private static Object toObject(LuaState L, int index) {
        if (index < 0) index = L.getTop() + index + 1;
        switch (L.type(index)) {
            case STRING: return text(L, index);
            case NUMBER: return L.toNumber(index);
            case BOOLEAN: return L.toBoolean(index);
            case TABLE: {
                int length = L.length(index);
                if (length > 0) {
                    List<Object> list = new ArrayList<>();
                    for (int i = 1; i <= length; i++) {
                        L.rawGet(index, i);
                        Object item = toObject(L, -1);
                        if (item != null) list.add(item);
                        L.pop(1);
                    }
                    return list;
                }
                Map<String, Object> map = new HashMap<>();
                L.pushNil();
                while (L.next(index)) {
                    String key = L.type(-2) == LuaType.STRING ? text(L, -2) : null;
                    if (key != null) {
                        Object item = toObject(L, -1);
                        if (item != null) map.put(key, item);
                    }
                    L.pop(1);
                }
                return map;
            }
            default: return null;
        }
    }

    private abstract static class Fn implements NamedJavaFunction {
        private final String name;
        Fn(String name) { this.name = name; }
        @Override public String getName() { return name; }
        @Override public int invoke(LuaState L) { return call(L); }
        abstract int call(LuaState L);
    }
}
