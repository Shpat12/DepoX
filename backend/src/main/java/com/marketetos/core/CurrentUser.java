package com.marketetos.core;

import java.util.Set;
import java.util.UUID;

public record CurrentUser(UUID id, UUID businessId, String kind, String name, String username,
                          Set<String> permissions, Set<UUID> stores, String timezone,
                          boolean mustChangePassword, boolean twoStepDue, boolean subscriptionExpired) {
    public boolean can(Perm p) { return permissions.contains(p.key); }

    public boolean owner() { return kind.equals("owner"); }

    public boolean superAdmin() { return kind.equals("super_admin"); }
}
