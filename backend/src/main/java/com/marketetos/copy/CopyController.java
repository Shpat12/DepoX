package com.marketetos.copy;

import com.marketetos.core.*;
import com.marketetos.core.Access.Kind;
import jakarta.servlet.http.*;
import org.springframework.transaction.annotation.*;
import org.springframework.web.bind.annotation.*;

import java.io.IOException;
import java.util.*;

@RestController
@RequestMapping("/api")
@Transactional
public class CopyController {
    private final Db db;
    private final MarketCopy copy;
    private final Audit audit;

    public CopyController(Db db, MarketCopy copy, Audit audit) {
        this.db = db;
        this.copy = copy;
        this.audit = audit;
    }

    /** E gjithë kopja e marketit, vetëm për pronarin. */
    @Access(Perm.SETTINGS)
    @GetMapping("/settings/copy")
    @Transactional(isolation = Isolation.REPEATABLE_READ)
    public void write(HttpServletResponse res) throws IOException {
        if (!Ctx.user().owner()) throw ApiException.forbidden("Këtë e bën vetëm pronari.");
        audit.log("copy.write", null, null, "Mori një kopje të plotë të marketit");
        res.setContentType("application/octet-stream");
        copy.write(res.getOutputStream());
    }

    @Access(kind = Kind.SUPER_ADMIN)
    @PostMapping("/admin/restore")
    public Map<String, Object> read(HttpServletRequest req) throws IOException { return copy.read(req.getInputStream()); }

    /** Gjendja e kopjeve rezervë të serverit: e fundit e secilit lloj dhe e fundit që doli mirë. */
    @Access(kind = Kind.SUPER_ADMIN)
    @GetMapping("/admin/backups")
    public Map<String, Object> backups() {
        var out = new LinkedHashMap<String, Object>();
        out.put("last", db.list("select distinct on (kind) kind, at, ok, bytes, message, (select max(at) from backup_log g where g.kind = b.kind and g.ok) as good_at from backup_log b order by kind, at desc"));
        out.put("recent", db.list("select kind, at, ok, bytes, message from backup_log order by at desc limit 30"));
        return out;
    }
}
