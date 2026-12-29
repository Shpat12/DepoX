package com.marketetos.core;

import org.springframework.boot.context.properties.ConfigurationProperties;

@ConfigurationProperties("app")
public record AppProps(String version, String adminUsername, String adminPassword, boolean demo, String demoPassword, String fiscalLiveUrl, String fiscalTestUrl, Long fiscalAppId, String fiscalDeveloper) {}
