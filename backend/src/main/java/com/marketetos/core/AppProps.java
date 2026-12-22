package com.marketetos.core;

import org.springframework.boot.context.properties.ConfigurationProperties;

@ConfigurationProperties("app")
public record AppProps(String adminUsername, String adminPassword, boolean demo, String fiscalLiveUrl, String fiscalTestUrl) {}
