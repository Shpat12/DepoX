package com.marketetos.core;

import org.springframework.jdbc.datasource.DataSourceUtils;
import org.springframework.jdbc.support.JdbcTransactionManager;
import org.springframework.stereotype.Component;
import org.springframework.transaction.CannotCreateTransactionException;
import org.springframework.transaction.TransactionDefinition;

import javax.sql.DataSource;
import java.sql.Connection;
import java.sql.SQLException;

/**
 * Çdo transaksion i nisur nga një përdorues marketi kalon në rolin e kufizuar të databazës dhe lidhet me
 * biznesin e tij. SET LOCAL skadon bashkë me transaksionin, prandaj asgjë nuk mbetet në connection pool.
 */
@Component("transactionManager")
public class TenantTransactionManager extends JdbcTransactionManager {
    public TenantTransactionManager(DataSource ds) { super(ds); }

    @Override
    protected void doBegin(Object transaction, TransactionDefinition definition) {
        super.doBegin(transaction, definition);
        CurrentUser u = Ctx.orNull();
        if (u == null || u.businessId() == null) return;
        try {
            Connection c = DataSourceUtils.getConnection(obtainDataSource());
            try (var st = c.createStatement(); var ps = c.prepareStatement("select set_config('app.business_id', ?, true)")) {
                st.execute("set local role app_tenant");
                ps.setString(1, u.businessId().toString());
                ps.execute();
            } finally {
                DataSourceUtils.releaseConnection(c, obtainDataSource());
            }
        } catch (SQLException e) {
            doCleanupAfterCompletion(transaction);
            throw new CannotCreateTransactionException("S'u vendos konteksti i marketit", e);
        }
    }
}
