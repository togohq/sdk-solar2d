package plugin.togohq;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.Map;

import org.junit.Test;

import ai.togohq.TogoConfig;
import ai.togohq.TogoConsent;
import ai.togohq.TogoError;
import ai.togohq.TogoErrorCode;
import ai.togohq.TogoExperiment;
import ai.togohq.TogoExperimentStatus;

/** The conversions between what LuaLoader hands over and the Android SDK's types. */
public class TogoBridgeTest {
    @Test public void optionsBecomeAConfig() {
        Map<String, Object> options = new HashMap<>();
        options.put("writeKey", "togo_pkt_x");
        options.put("endpoint", "http://10.0.2.2:8799");
        options.put("sessionTimeoutSeconds", 600.0);
        options.put("consent", "pending");
        options.put("consentBufferMaxEvents", 7.0);
        options.put("appVersion", "4.2");
        options.put("appBuild", "42");
        options.put("defaultProperties", Collections.singletonMap("level", 3.0));
        options.put("sdkName", "sdk-solar2d");
        options.put("sdkVersion", "1.0.0");
        TogoConfig config = TogoBridge.config(options, error -> {});
        assertEquals("togo_pkt_x", config.getWriteKey());
        assertEquals("http://10.0.2.2:8799", config.getEndpoint());
        assertEquals(600L, config.getSessionTimeoutSeconds());
        assertEquals(TogoConsent.PENDING, config.getConsent());
        assertEquals(7, config.getConsentBufferMaxEvents());
        assertEquals("4.2", config.getAppVersion());
        assertEquals("42", config.getAppBuild());
        assertEquals(Collections.singletonMap("level", 3L), config.getDefaultProperties());
        assertNotNull(config.getOnError());
    }

    @Test public void missingOptionsKeepTheSdksDefaults() {
        TogoConfig config = TogoBridge.config(new HashMap<>(), error -> {});
        assertEquals("", config.getWriteKey());
        assertEquals(TogoConfig.DEFAULT_ENDPOINT, config.getEndpoint());
        assertEquals(1800L, config.getSessionTimeoutSeconds());
        assertEquals(TogoConsent.NOT_REQUIRED, config.getConsent());
    }

    @Test public void luaNumbersBooleansAndStringsKeepTheirTypes() {
        Map<String, Object> in = new HashMap<>();
        in.put("level", 3.0);
        in.put("stars", 2.5);
        in.put("perfect", true);
        in.put("world", "jungle");
        in.put("nested", Collections.singletonMap("a", 1.0));
        in.put("nan", Double.NaN);
        in.put("big", 1e300);
        Map<String, Object> out = TogoBridge.properties(in);
        assertEquals(3L, out.get("level"));
        assertEquals(2.5, out.get("stars"));
        assertEquals(true, out.get("perfect"));
        assertEquals("jungle", out.get("world"));
        assertEquals(1e300, out.get("big"));
        assertFalse(out.containsKey("nested"));
        assertFalse(out.containsKey("nan"));
    }

    @Test public void theWireConsentMapsAndAnUnknownOneIsNull() {
        assertEquals(TogoConsent.NOT_REQUIRED, TogoBridge.consent("not_required"));
        assertEquals(TogoConsent.DENIED, TogoBridge.consent("denied"));
        assertNull(TogoBridge.consent("notRequired"));
        assertNull(TogoBridge.consent(null));
    }

    @Test public void anErrorBecomesWhatOnErrorReads() {
        TogoError error = new TogoError(TogoErrorCode.EVENT_NAME_RESERVED, "m", Arrays.asList("e1"), "$x", "p");
        Map<String, Object> event = TogoBridge.errorEvent(error);
        assertEquals("error", event.get("kind"));
        assertEquals("event_name_reserved", event.get("code"));
        assertEquals("m", event.get("message"));
        assertEquals(Arrays.asList("e1"), event.get("eventIds"));
        assertEquals("$x", event.get("eventName"));
        assertEquals("p", event.get("property"));
    }

    @Test public void aPersonUpdateIsBuiltFromAnyMixOfFields() {
        Map<String, Object> update = new HashMap<>();
        update.put("email", "a@b.co");
        update.put("name", false);
        update.put("set", Collections.singletonMap("plan", "pro"));
        update.put("unset", Arrays.asList("old", 3.0));
        assertNotNull(TogoBridge.personUpdate(update));
        assertNotNull(TogoBridge.personUpdate(new HashMap<>()));
    }

    @Test public void theExperimentsToPreloadAndTheAssignEndpointReachTheConfig() {
        Map<String, Object> options = new HashMap<>();
        options.put("experiments", Arrays.asList("level_select", 3.0));
        options.put("assignEndpoint", "https://assign.example.test");
        TogoConfig config = TogoBridge.config(options, error -> {});
        assertEquals(Collections.singletonList("level_select"), config.getExperiments());
        assertEquals("https://assign.example.test", config.getAssignEndpoint());
        TogoConfig defaults = TogoBridge.config(new HashMap<>(), error -> {});
        assertTrue(defaults.getExperiments().isEmpty());
        assertEquals(TogoConfig.DEFAULT_ASSIGN_ENDPOINT, defaults.getAssignEndpoint());
    }

    @Test public void anExperimentBecomesWhatTheListenerReads() {
        Map<String, Object> event = TogoBridge.experimentEvent(
            new TogoExperiment("level_select", TogoExperimentStatus.ACTIVE, "hard", true), 4);
        assertEquals("experiment", event.get("kind"));
        assertEquals(4L, event.get("id"));
        assertEquals("level_select", event.get("experiment"));
        assertEquals("active", event.get("status"));
        assertEquals("hard", event.get("variant"));
        assertEquals("a Boolean, which LuaLoader pushes as one", Boolean.TRUE, event.get("participating"));

        Map<String, Object> none = TogoBridge.experiment(
            new TogoExperiment("level_select", TogoExperimentStatus.UNAVAILABLE, null, false));
        assertFalse("no variant, no key: nil in Lua", none.containsKey("variant"));
        assertEquals(Boolean.FALSE, none.get("participating"));
    }
}
