package com.marketetos;

import com.marketetos.core.AppProps;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.boot.context.properties.EnableConfigurationProperties;
import org.springframework.scheduling.annotation.EnableScheduling;

@SpringBootApplication
@EnableConfigurationProperties(AppProps.class)
@EnableScheduling
public class MarketetOsApplication {
    public static void main(String[] args) {
        SpringApplication.run(MarketetOsApplication.class, args);
    }
}
