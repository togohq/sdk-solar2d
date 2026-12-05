package plugin.togohq;

import android.content.Context;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

import ai.togohq.Togo;
import ai.togohq.TogoConfig;
import ai.togohq.TogoConsent;
import ai.togohq.TogoError;
import ai.togohq.TogoExperiment;
import ai.togohq.TogoPersonProperties;
import ai.togohq.wrapper.TogoWrapper;

/**
 * plugin.togohq on Android: the Togo Android SDK, called with the plain values a
 * Lua table becomes (LuaLoader). Everything here is conversion — sessions, the
 * queue, consent and the app lifecycle are the SDK's. No Corona type appears, so
 * this compiles and is tested without Solar2D.
 */
public final class TogoBridge {
    /** What the Lua side's dispatch receives: { kind = "error", ... }, { kind = "flush", id = N } or { kind = "experiment", id = N, ... }. */
    public interface Dispatch {
        void dispatch(Map<String, Object> event);
    }

    private TogoBridge() {}

    public static void setup(Context context, Map<String, Object> options, final Dispatch dispatch) {
        Togo.setup(context, config(options, error -> dispatch.dispatch(errorEvent(error))));
    }

    /** The three calls that send an event return its id, or null when there is none. */
    public static String track(String eventName, Map<String, Object> properties) {
        return Togo.track(eventName, properties(properties));
    }

    public static String identify(String userId) {
        return Togo.identify(userId);
    }

    public static String setPersonProperties(Map<String, Object> update) {
        return Togo.setPersonProperties(personUpdate(update));
    }

    public static void reset() {
        Togo.reset();
    }

    /** The wire spelling: not_required, pending, granted or denied. */
    public static void setConsent(String wire) {
        TogoConsent consent = consent(wire);
        if (consent != null) Togo.setConsent(consent);
    }

    public static String getConsent() {
        return Togo.getConsent().getValue();
    }

    public static String getAnonymousId() {
        return Togo.getAnonymousId();
    }

    public static String getDeviceId() {
        return Togo.getDeviceId();
    }

    public static String getSessionId() {
        return Togo.getSessionId();
    }

    public static void flush(final long id, final Dispatch dispatch) {
        Togo.flush(() -> {
            Map<String, Object> event = new HashMap<>();
            event.put("kind", "flush");
            event.put("id", id);
            dispatch.dispatch(event);
        });
    }

    /** The answer arrives on the main thread; LuaLoader hands it to the Lua thread. */
    public static void getExperiment(String name, final long id, final Dispatch dispatch) {
        Togo.getExperiment(name, result -> dispatch.dispatch(experimentEvent(result, id)));
    }

    /** The stored answer as the Lua side reads it, or null when there is none. */
    public static Map<String, Object> cachedExperiment(String name) {
        TogoExperiment result = Togo.cachedExperiment(name);
        return result == null ? null : experiment(result);
    }

    // Conversion, tested on its own.

    /** togo.init's plain options as a TogoConfig that names the wrapper. */
    static TogoConfig config(Map<String, Object> options, ai.togohq.TogoErrorListener onError) {
        TogoConfig.Builder builder = new TogoConfig.Builder(string(options, "writeKey"));
        String endpoint = string(options, "endpoint");
        if (endpoint != null) builder.endpoint(endpoint);
        Object seconds = options.get("sessionTimeoutSeconds");
        if (seconds instanceof Number) builder.sessionTimeoutSeconds(((Number) seconds).longValue());
        TogoConsent consent = consent(string(options, "consent"));
        if (consent != null) builder.consent(consent);
        Object max = options.get("consentBufferMaxEvents");
        if (max instanceof Number) builder.consentBufferMaxEvents(((Number) max).intValue());
        Object defaults = options.get("defaultProperties");
        if (defaults instanceof Map) builder.defaultProperties(properties(map(defaults)));
        builder.appVersion(string(options, "appVersion"));
        builder.appBuild(string(options, "appBuild"));
        Object experiments = options.get("experiments");
        if (experiments instanceof List) {
            List<String> names = new ArrayList<>();
            for (Object name : (List<?>) experiments) {
                if (name instanceof String) names.add((String) name);
            }
            builder.experiments(names);
        }
        String assignEndpoint = string(options, "assignEndpoint");
        if (assignEndpoint != null) builder.assignEndpoint(assignEndpoint);
        TogoWrapper.set(builder, string(options, "sdkName"), string(options, "sdkVersion"));
        builder.onError(onError);
        return builder.build();
    }

    /**
     * A property map. A Lua number is a double: a whole one within 2^53 is a
     * Long, as JSON writes it, and any other a Double. A value that is not a
     * string, a number or a boolean is left out (togohq.lua already reported it).
     */
    static Map<String, Object> properties(Map<String, Object> map) {
        Map<String, Object> out = new HashMap<>();
        if (map == null) return out;
        for (Map.Entry<String, Object> entry : map.entrySet()) {
            Object value = value(entry.getValue());
            if (value != null) out.put(entry.getKey(), value);
        }
        return out;
    }

    static Object value(Object value) {
        if (value instanceof String || value instanceof Boolean) return value;
        if (value instanceof Number) {
            double d = ((Number) value).doubleValue();
            if (Double.isNaN(d) || Double.isInfinite(d)) return null;
            if (d == Math.rint(d) && Math.abs(d) <= 9_007_199_254_740_992.0) return (long) d;
            return d;
        }
        return null;
    }

    /** email and name: a string sets it, false removes it, absent leaves it. */
    static TogoPersonProperties personUpdate(Map<String, Object> update) {
        TogoPersonProperties.Builder builder = new TogoPersonProperties.Builder();
        Object email = update.get("email");
        if (email instanceof String) builder.email((String) email);
        else if (Boolean.FALSE.equals(email)) builder.removeEmail();
        Object name = update.get("name");
        if (name instanceof String) builder.name((String) name);
        else if (Boolean.FALSE.equals(name)) builder.removeName();
        if (update.get("set") instanceof Map) builder.set(properties(map(update.get("set"))));
        if (update.get("setOnce") instanceof Map) builder.setOnce(properties(map(update.get("setOnce"))));
        Object unset = update.get("unset");
        if (unset instanceof List) {
            List<String> keys = new ArrayList<>();
            for (Object key : (List<?>) unset) {
                if (key instanceof String) keys.add((String) key);
            }
            builder.unset(keys);
        }
        return builder.build();
    }

    /** An experiment's answer as the Lua side reads it: participating a Boolean; no variant, no key. */
    static Map<String, Object> experiment(TogoExperiment result) {
        Map<String, Object> event = new HashMap<>();
        event.put("experiment", result.getExperiment());
        event.put("status", result.getStatus().getValue());
        event.put("participating", result.getParticipating());
        if (result.getVariant() != null) event.put("variant", result.getVariant());
        return event;
    }

    static Map<String, Object> experimentEvent(TogoExperiment result, long id) {
        Map<String, Object> event = experiment(result);
        event.put("kind", "experiment");
        event.put("id", id);
        return event;
    }

    /** A TogoError as the Lua side's onError reads it. */
    static Map<String, Object> errorEvent(TogoError error) {
        Map<String, Object> event = new HashMap<>();
        event.put("kind", "error");
        event.put("code", error.getCode().getValue());
        event.put("message", error.getMessage());
        event.put("eventIds", new ArrayList<>(error.getEventIds()));
        if (error.getEventName() != null) event.put("eventName", error.getEventName());
        if (error.getProperty() != null) event.put("property", error.getProperty());
        return event;
    }

    static TogoConsent consent(String wire) {
        if (wire == null) return null;
        for (TogoConsent consent : TogoConsent.values()) {
            if (consent.getValue().equals(wire)) return consent;
        }
        return null;
    }

    private static String string(Map<String, Object> map, String key) {
        Object value = map.get(key);
        return value instanceof String ? (String) value : null;
    }

    @SuppressWarnings("unchecked")
    private static Map<String, Object> map(Object value) {
        return (Map<String, Object>) value;
    }
}
