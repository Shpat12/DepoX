package com.marketetos.supply;

import com.marketetos.core.*;
import org.slf4j.LoggerFactory;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.multipart.MultipartFile;

import java.io.IOException;
import java.nio.file.*;
import java.util.*;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;

/**
 * Lexon foton e një fature për një pajisje që nuk mundet vetë. Fotoja nuk ruhet.
 * Pa transaksion: leximi zgjat disa sekonda dhe nuk duhet ta mbajë zënë një lidhje me databazën.
 */
@RestController
@RequestMapping("/api/supply/read")
public class ReadController {
    /** Sa memorie e lirë duhet, që leximi të mos e rrezikojë vetë serverin. */
    private static final int NEEDED_MB = 600;
    private final Semaphore one = new Semaphore(1, true);

    private static boolean room() {
        try (var l = Files.lines(Path.of("/proc/meminfo"))) {
            return l.filter(x -> x.startsWith("MemAvailable:")).mapToLong(x -> Long.parseLong(x.replaceAll("\\D", ""))).findFirst().orElse(Long.MAX_VALUE) / 1024 > NEEDED_MB;
        } catch (IOException e) {
            return true; // jo Linux
        }
    }

    @Access(Perm.SUPPLY)
    @PostMapping
    public Map<String, Object> read(@RequestParam MultipartFile file) throws Exception {
        // Një lexim njëherësh; të tjerët presin radhën.
        if (!one.tryAcquire(60, TimeUnit.SECONDS)) throw new ApiException(429, "busy", "Serveri po lexon fatura të tjera. Provoni përsëri pas pak.");
        try {
            if (!room()) throw new ApiException(507, "no_memory", "Serveri nuk ka memorie të lirë për leximin e fotos.");
            var pic = Ocr.open(file.getBytes());
            if (pic == null) throw ApiException.bad("Skedari nuk është foto JPG, ose është shumë i madh.");
            var r = Ocr.read(pic);
            return Map.of("words", r.words().stream().map(w -> List.of(w.text(), w.x0(), w.y0(), w.x1(), w.y1(), w.h(), w.sure())).toList(), "sure", r.sure(), "width", r.width(), "height", r.height(),
                    "picture", Base64.getEncoder().encodeToString(r.picture()));
        } catch (ai.onnxruntime.OrtException | LinkageError e) {
            LoggerFactory.getLogger(getClass()).error("Leximi i fotos dështoi", e);
            throw new ApiException(500, "read_failed", "Serveri nuk e lexoi dot foton.");
        } finally {
            one.release();
        }
    }
}
