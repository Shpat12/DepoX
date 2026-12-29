package com.marketetos.core;

import com.marketetos.core.Access.Kind;
import org.springframework.web.bind.annotation.*;

import java.util.Map;

/** E thërret aplikacioni para kyçjes: a është kjo adresë server i MarketetOS dhe a përputhen versionet. */
@RestController
@RequestMapping("/api/info")
public class InfoController {
    /** Rritet kur një ndryshim i serverit nuk punon më me aplikacionet e vjetra. */
    static final int API = 1;
    /** Rritet kur aplikacioni i ri ka nevojë për një server të ri. */
    static final int LEVEL = 11;

    private final com.marketetos.auth.Setup setup;

    public InfoController(com.marketetos.auth.Setup setup) { this.setup = setup; }

    @Access(kind = Kind.PUBLIC)
    @GetMapping
    public Map<String, Object> info() { return Map.of("app", "marketetos", "api", API, "level", LEVEL, "setup", setup.open()); }
}
