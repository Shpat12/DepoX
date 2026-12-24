package com.marketetos.supply;

import ai.onnxruntime.*;

import javax.imageio.*;
import javax.imageio.stream.*;
import java.awt.*;
import java.awt.geom.AffineTransform;
import java.awt.image.*;
import java.io.*;
import java.nio.FloatBuffer;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.List;

/** Shkronjat e një fotoje, për pajisjet që nuk munden vetë. I njëjti model dhe të njëjtat hapa si {@code app/lib/core/ocr.dart}: çdo ndryshim bëhet te të dy. */
final class Ocr {
    /** Skajet e fjalës mbi foto, lartësia dhe sa i sigurt është modeli. */
    record Word(String text, double x0, double y0, double x1, double y1, double h, double sure) {}
    record Result(List<Word> words, double sure, int width, int height, byte[] picture) {}
    private record Box(double x, double y, double w, double h, double a) {}
    private record Page(List<Word> words, double sure, boolean tall) {}

    private static final int LONGEST = 2300, FIND = 1600;
    private static final Map<Character, Character> OURS = Map.ofEntries(Map.entry('ě', 'ë'), Map.entry('ē', 'ë'), Map.entry('ĕ', 'ë'), Map.entry('ė', 'ë'), Map.entry('Ě', 'Ë'), Map.entry('Ē', 'Ë'),
            Map.entry('ć', 'ç'), Map.entry('č', 'ç'), Map.entry('Ć', 'Ç'), Map.entry('Č', 'Ç'), Map.entry('θ', '0'), Map.entry('，', ','), Map.entry('．', '.'));

    static { ImageIO.setUseCache(false); }

    private Ocr() {}

    private static byte[] file(String name) throws IOException {
        try (InputStream in = Ocr.class.getResourceAsStream("/ocr/" + name)) { return Objects.requireNonNull(in, name).readAllBytes(); }
    }

    /** Null kur skedari nuk është foto, ose është më e madhe se çka dërgon aplikacioni: madhësia shihet para se të hapet. */
    static BufferedImage open(byte[] photo) throws IOException {
        try (ImageInputStream in = ImageIO.createImageInputStream(new ByteArrayInputStream(photo))) {
            Iterator<ImageReader> all = ImageIO.getImageReadersByFormatName("jpeg");
            ImageReader r = all.next();
            try {
                r.setInput(in, true, true);
                int w = r.getWidth(0), h = r.getHeight(0);
                if (Math.min(w, h) < 32 || Math.max(w, h) > 2 * LONGEST) return null;
                return r.read(0);
            } catch (IIOException | IllegalArgumentException e) {
                return null;
            } finally {
                r.dispose();
            }
        }
    }

    /** Modeli ngarkohet vetëm gjatë leximit dhe memoria kthehet në fund. */
    static Result read(BufferedImage raw) throws IOException, OrtException {
        double k = (double) LONGEST / Math.max(raw.getWidth(), raw.getHeight());
        BufferedImage pic = scale(raw, k < 1 || k > 1.6 ? Math.min(k, 1.6) : 1);
        OrtEnvironment env = OrtEnvironment.getEnvironment();
        List<String> lines = new String(file("shkronjat.txt"), StandardCharsets.UTF_8).lines().toList(), letters = new ArrayList<>(List.of(""));
        letters.addAll(lines);
        letters.add(" ");
        try (var o = new OrtSession.SessionOptions()) {
            o.setIntraOpNumThreads(2);
            o.setInterOpNumThreads(1);
            try (OrtSession find = env.createSession(file("det.onnx"), o); OrtSession read = env.createSession(file("rec.onnx"), o)) {
                Page p = page(env, find, read, letters, pic);
                if (p.tall) {
                    BufferedImage a = turn(pic, 1), c = turn(pic, 3);
                    Page b = page(env, find, read, letters, a), d = b.sure < .85 ? page(env, find, read, letters, c) : b;
                    boolean other = d.sure > b.sure;
                    pic = other ? c : a;
                    p = other ? d : b;
                } else if (p.sure < .7 && p.words.size() > 10) {
                    BufferedImage a = turn(pic, 2);
                    Page b = page(env, find, read, letters, a);
                    if (b.sure > p.sure + .1) {
                        pic = a;
                        p = b;
                    }
                }
                var out = new ByteArrayOutputStream();
                ImageIO.write(pic, "jpg", out);
                return new Result(p.words, p.sure, pic.getWidth(), pic.getHeight(), out.toByteArray());
            }
        }
    }

    private static BufferedImage draw(BufferedImage from, int w, int h, AffineTransform t) {
        var out = new BufferedImage(w, h, BufferedImage.TYPE_3BYTE_BGR);
        Graphics2D g = out.createGraphics();
        g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, t.getScaleX() > 1 ? RenderingHints.VALUE_INTERPOLATION_BICUBIC : RenderingHints.VALUE_INTERPOLATION_BILINEAR);
        g.drawImage(from, t, null);
        g.dispose();
        return out;
    }

    private static BufferedImage scale(BufferedImage p, double k) {
        int w = (int) Math.round(p.getWidth() * k), h = (int) Math.round(p.getHeight() * k);
        return draw(p, w, h, AffineTransform.getScaleInstance((double) w / p.getWidth(), (double) h / p.getHeight()));
    }

    private static BufferedImage turn(BufferedImage p, int quarters) {
        int w = p.getWidth(), h = p.getHeight();
        var t = switch (quarters) {
            case 1 -> new AffineTransform(0, 1, -1, 0, h, 0);
            case 2 -> new AffineTransform(-1, 0, 0, -1, w, h);
            default -> new AffineTransform(0, -1, 1, 0, 0, w);
        };
        return quarters == 2 ? draw(p, w, h, t) : draw(p, h, w, t);
    }

    private static byte[] pixels(BufferedImage p) { return ((DataBufferByte) p.getRaster().getDataBuffer()).getData(); }

    private record Out(float[] data, long[] shape) {}

    private static Out run(OrtEnvironment env, OrtSession s, float[] in, long... shape) throws OrtException {
        try (OnnxTensor x = OnnxTensor.createTensor(env, FloatBuffer.wrap(in), shape); OrtSession.Result r = s.run(Map.of("x", x))) {
            OnnxTensor t = (OnnxTensor) r.get(0);
            FloatBuffer b = t.getFloatBuffer();
            float[] out = new float[b.remaining()];
            b.get(out);
            return new Out(out, t.getInfo().getShape());
        }
    }

    private static Page page(OrtEnvironment env, OrtSession find, OrtSession read, List<String> letters, BufferedImage pic) throws OrtException {
        List<Box> boxes = boxes(env, find, pic);
        if (boxes.size() > 5 && boxes.stream().filter(b -> b.h > b.w * 1.6).count() > boxes.size() * .5) return new Page(List.of(), 0, true);
        List<Word> words = new ArrayList<>();
        double sure = 0;
        int n = 0;
        // Pjesët me gjatësi të ngjashme lexohen bashkë.
        boxes.sort(Comparator.comparingDouble(b -> b.w / b.h));
        byte[] px = pixels(pic);
        for (int i = 0; i < boxes.size(); i += 6) {
            List<Box> part = boxes.subList(i, Math.min(i + 6, boxes.size()));
            int[] widths = part.stream().mapToInt(b -> Math.max(16, (int) Math.ceil(48 * b.w / b.h))).toArray();
            int w = Math.clamp((Arrays.stream(widths).max().orElse(32) + 7) / 8 * 8, 32, 3200);
            float[] data = new float[part.size() * 3 * 48 * w];
            for (int k = 0; k < part.size(); k++) strip(px, pic.getWidth(), pic.getHeight(), part.get(k), Math.min(widths[k], w), w, data, k * 3 * 48 * w);
            Out r = run(env, read, data, part.size(), 3, 48, w);
            int steps = (int) r.shape[1], classes = (int) r.shape[2];
            for (int k = 0; k < part.size(); k++) {
                Box b = part.get(k);
                double real = Math.min(widths[k], w), perStep = (double) w / steps, from = 0, to = 0, conf = 0;
                int last = 0, chars = 0;
                var text = new StringBuilder();
                for (int t = 0; t <= steps; t++) {
                    int best = 0;
                    float top = 0;
                    if (t < steps) {
                        int at = (k * steps + t) * classes;
                        top = r.data[at];
                        for (int c = 1; c < classes; c++) if (r.data[at + c] > top) { best = c; top = r.data[at + c]; }
                    }
                    String ch = best != 0 && best != last ? letters.get(best) : null;
                    if (t == steps || ch != null && ch.isBlank()) {
                        if (!text.isEmpty()) {
                            // Vendi i fjalës brenda pjesës, i kthyer te fotoja.
                            double a = (from / real - .5) * 2 * b.w, z = (Math.min(to, real) / real - .5) * 2 * b.w, c = Math.cos(b.a), s = Math.sin(b.a);
                            words.add(new Word(text.toString(), b.x + a * c, b.y + a * s, b.x + z * c, b.y + z * s, b.h * 2, conf / chars));
                            sure += conf;
                            n += chars;
                        }
                        text.setLength(0);
                        conf = 0;
                        chars = 0;
                    } else if (ch != null) {
                        if (text.isEmpty()) from = t * perStep;
                        text.append(ch.length() == 1 ? String.valueOf(OURS.getOrDefault(ch.charAt(0), ch.charAt(0))) : ch);
                        conf += top;
                        chars++;
                    }
                    if (best != 0) to = (t + 1) * perStep;
                    last = best;
                }
            }
        }
        return new Page(words, n == 0 ? 0 : sure / n, false);
    }

    private static List<Box> boxes(OrtEnvironment env, OrtSession find, BufferedImage full) throws OrtException {
        double k = Math.min(1, (double) FIND / Math.max(full.getWidth(), full.getHeight()));
        BufferedImage pic = k == 1 ? full : scale(full, k);
        int pw = pic.getWidth(), ph = pic.getHeight(), w = (pw + 31) / 32 * 32, h = (ph + 31) / 32 * 32;
        byte[] px = pixels(pic);
        float[] data = new float[3 * w * h];
        double[] mean = {.406, .456, .485}, std = {.225, .224, .229}; // BGR
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) for (int c = 0; c < 3; c++)
            data[c * w * h + y * w + x] = (float) (((y < ph && x < pw ? px[(y * pw + x) * 3 + c] & 255 : 0) / 255.0 - mean[c]) / std[c]);
        float[] map = run(env, find, data, 1, 3, h, w).data;
        boolean[] seen = new boolean[w * h];
        List<Box> out = new ArrayList<>();
        int[] stack = new int[w * h], left = new int[h], right = new int[h];
        for (int s = 0; s < map.length; s++) {
            if (seen[s] || map[s] < .25) continue;
            // Një njollë teksti: skajet e saj për çdo rresht dhe besueshmëria mesatare.
            int size = 0, n = 0, low = s / w, high = low;
            double sum = 0;
            left[low] = w;
            right[low] = -1;
            stack[size++] = s;
            seen[s] = true;
            while (size > 0) {
                int p = stack[--size], x = p % w, y = p / w;
                n++;
                sum += map[p];
                while (y < low) { left[--low] = w; right[low] = -1; }
                while (y > high) { left[++high] = w; right[high] = -1; }
                left[y] = Math.min(left[y], x);
                right[y] = Math.max(right[y], x);
                for (int side = 0; side < 4; side++) {
                    int q = switch (side) { case 0 -> x > 0 ? p - 1 : -1; case 1 -> x < w - 1 ? p + 1 : -1; case 2 -> p - w; default -> y < h - 1 ? p + w : -1; };
                    if (q >= 0 && !seen[q] && map[q] >= .25) {
                        seen[q] = true;
                        stack[size++] = q;
                    }
                }
            }
            if (n < 8 || sum / n < .4) continue;
            List<double[]> pts = new ArrayList<>();
            for (int y = low; y <= high; y++) for (int dy = 0; dy < 2; dy++) {
                pts.add(new double[]{left[y], y + dy});
                pts.add(new double[]{right[y] + 1.0, y + dy});
            }
            Box b = smallest(pts);
            // Modeli e shënon vetëm bërthamën e shkronjave: kutia zgjerohet.
            double grow = b.w * b.h * 4 * 1.5 / ((b.w + b.h) * 4);
            if (b.h * 2 < 3) continue;
            out.add(new Box(b.x / k, b.y / k, (b.w + grow) / k, (b.h + grow) / k, b.a));
        }
        return out;
    }

    private static double cross(double[] o, double[] a, double[] b) { return (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0]); }

    private static void half(List<double[]> pts, List<double[]> hull) {
        List<double[]> r = new ArrayList<>();
        for (double[] p : pts) {
            while (r.size() > 1 && cross(r.get(r.size() - 2), r.getLast(), p) <= 0) r.removeLast();
            r.add(p);
        }
        r.removeLast();
        hull.addAll(r);
    }

    /** Drejtkëndëshi më i vogël rreth pikave, me anën e gjatë pothuajse horizontale. */
    private static Box smallest(List<double[]> pts) {
        pts.sort(Comparator.<double[]>comparingDouble(p -> p[0]).thenComparingDouble(p -> p[1]));
        List<double[]> hull = new ArrayList<>();
        half(pts, hull);
        half(pts.reversed(), hull);
        Box best = null;
        for (int i = 0; i < hull.size(); i++) {
            double[] p = hull.get(i), q = hull.get((i + 1) % hull.size());
            double a = Math.atan2(q[1] - p[1], q[0] - p[0]);
            while (a > Math.PI / 4) a -= Math.PI / 2;
            while (a <= -Math.PI / 4) a += Math.PI / 2;
            double c = Math.cos(a), s = Math.sin(a), x0 = Double.MAX_VALUE, x1 = -x0, y0 = x0, y1 = -x0;
            for (double[] e : hull) {
                double u = e[0] * c + e[1] * s, v = e[1] * c - e[0] * s;
                x0 = Math.min(x0, u);
                x1 = Math.max(x1, u);
                y0 = Math.min(y0, v);
                y1 = Math.max(y1, v);
            }
            double w = (x1 - x0) / 2, h = (y1 - y0) / 2, u = (x0 + x1) / 2, v = (y0 + y1) / 2;
            if (best == null || w * h < best.w * best.h) best = new Box(u * c - v * s, u * s + v * c, w, h, a);
        }
        return best;
    }

    /** Pret pjesën e pjerrët dhe e shtrin në një shirit 48 pika të lartë. */
    private static void strip(byte[] px, int pw, int ph, Box b, int width, int row, float[] out, int at) {
        double c = Math.cos(b.a), s = Math.sin(b.a);
        for (int y = 0; y < 48; y++) {
            double v = ((y + .5) / 48 - .5) * 2 * b.h;
            for (int x = 0; x < width; x++) {
                double u = ((x + .5) / width - .5) * 2 * b.w, fx = Math.clamp(b.x + u * c - v * s - .5, 0, pw - 1.001), fy = Math.clamp(b.y + u * s + v * c - .5, 0, ph - 1.001);
                int x0 = (int) fx, y0 = (int) fy, p = (y0 * pw + x0) * 3, q = p + pw * 3;
                double dx = fx - x0, dy = fy - y0;
                for (int k = 0; k < 3; k++) {
                    double g = ((px[p + k] & 255) * (1 - dx) + (px[p + 3 + k] & 255) * dx) * (1 - dy) + ((px[q + k] & 255) * (1 - dx) + (px[q + 3 + k] & 255) * dx) * dy;
                    out[at + k * 48 * row + y * row + x] = (float) (g / 127.5 - 1);
                }
            }
        }
    }
}
