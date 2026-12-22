package com.marketetos.core;

import com.fasterxml.jackson.annotation.Nulls;
import org.springframework.boot.jackson.autoconfigure.JsonMapperBuilderCustomizer;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import tools.jackson.core.JsonParser;
import tools.jackson.databind.DeserializationContext;
import tools.jackson.databind.deser.std.StdScalarDeserializer;
import tools.jackson.databind.module.SimpleModule;

import java.util.Set;

/** Kufij për çdo tekst që hyn, që asnjë fushë e harruar të mos pranojë megabajtë ose shenja që databaza nuk i ruan. */
@Configuration
public class JsonConfig {
    private static final int MAX = 1000;
    /** Kuponi fiskal dhe çelësat janë të gjatë nga natyra. */
    private static final Set<String> LONG = Set.of("details", "qr", "csr", "publicKey", "signature");

    @Bean
    JsonMapperBuilderCustomizer strictText() {
        return b -> b.addModule(new SimpleModule().addDeserializer(String.class, new Text()))
                .changeDefaultNullHandling(n -> n.withContentNulls(Nulls.FAIL));
    }

    private static class Text extends StdScalarDeserializer<String> {
        Text() { super(String.class); }

        @Override
        public String deserialize(JsonParser p, DeserializationContext c) {
            String s = p.getValueAsString();
            if (s == null) return (String) c.handleUnexpectedToken(getValueType(c), p);
            if (s.length() > (p.currentName() != null && LONG.contains(p.currentName()) ? 200_000 : MAX) || s.indexOf(0) >= 0) return (String) c.handleWeirdStringValue(String.class, "", "tekst shumë i gjatë ose me shenja të palejuara");
            return s;
        }
    }
}
