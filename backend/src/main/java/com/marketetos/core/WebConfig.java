package com.marketetos.core;

import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.core.io.FileSystemResource;
import org.springframework.core.io.Resource;
import org.springframework.http.CacheControl;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.web.filter.OncePerRequestFilter;
import org.springframework.web.servlet.config.annotation.InterceptorRegistry;
import org.springframework.web.servlet.config.annotation.ResourceHandlerRegistry;
import org.springframework.web.servlet.config.annotation.ViewControllerRegistry;
import org.springframework.web.servlet.config.annotation.WebMvcConfigurer;
import org.springframework.web.servlet.resource.PathResourceResolver;

import java.io.IOException;
import java.nio.file.Path;
import java.time.Duration;

@Configuration
public class WebConfig implements WebMvcConfigurer {
    private final AuthInterceptor auth;
    private final AppProps props;

    public WebConfig(AuthInterceptor auth, AppProps props) {
        this.auth = auth;
        this.props = props;
    }

    @Bean
    static PasswordEncoder passwordEncoder() { return new BCryptPasswordEncoder(11); }

    @Override
    public void addInterceptors(InterceptorRegistry r) { r.addInterceptor(auth).addPathPatterns("/api/**"); }

    /** ResourceHandler refuzon rrugën bosh, prandaj «/» përcillet vetë te faqja. */
    @Override
    public void addViewControllers(ViewControllerRegistry r) { r.addViewController("/").setViewName("forward:/index.html"); }

    /** Frontend-i shërbehet nga i njëjti server; çdo rrugë e panjohur kthen index.html (SPA). */
    @Override
    public void addResourceHandlers(ResourceHandlerRegistry r) {
        String dir = "file:" + Path.of(props.webDir()).toAbsolutePath().normalize() + "/";
        r.addResourceHandler("/assets/**").addResourceLocations(dir + "assets/")
                .setCacheControl(CacheControl.maxAge(Duration.ofDays(365)).immutable());
        r.addResourceHandler("/**").addResourceLocations(dir).setCacheControl(CacheControl.noCache())
                .resourceChain(false).addResolver(new PathResourceResolver() {
                    @Override
                    protected Resource getResource(String path, Resource location) throws IOException {
                        if (path.startsWith("api/")) return null;
                        Resource found = super.getResource(path, location);
                        if (found != null) return found;
                        Resource index = new FileSystemResource(Path.of(props.webDir(), "index.html"));
                        return index.exists() ? index : null;
                    }
                });
    }

    @Bean
    OncePerRequestFilter securityHeaders() {
        return new OncePerRequestFilter() {
            @Override
            protected void doFilterInternal(HttpServletRequest req, HttpServletResponse res, FilterChain chain) throws ServletException, IOException {
                res.setHeader("X-Content-Type-Options", "nosniff");
                res.setHeader("X-Frame-Options", "SAMEORIGIN");
                res.setHeader("Referrer-Policy", "same-origin");
                res.setHeader("Content-Security-Policy", "default-src 'self'; img-src 'self' data: blob:; style-src 'self' 'unsafe-inline'; "
                        + "media-src 'self' blob:; object-src 'none'; base-uri 'self'; frame-ancestors 'self'");
                if (req.getRequestURI().startsWith("/api/")) res.setHeader("Cache-Control", "no-store");
                chain.doFilter(req, res);
            }
        };
    }
}
