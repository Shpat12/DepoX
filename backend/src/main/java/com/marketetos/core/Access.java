package com.marketetos.core;

import java.lang.annotation.*;

/** Kush mund ta thërrasë një endpoint. Endpoint-et pa këtë shënim refuzohen gjithmonë. */
@Retention(RetentionPolicy.RUNTIME)
@Target(ElementType.METHOD)
public @interface Access {
    /** Mjafton njëri nga këto privilegje. Bosh = çdo përdorues i kyçur i një marketi. */
    Perm[] value() default {};

    Kind kind() default Kind.BUSINESS;

    enum Kind { PUBLIC, SIGNED_IN, BUSINESS, SUPER_ADMIN }
}
