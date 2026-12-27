---
title: "EF Core through the eyes of a DBA – migration history is not a database audit trail"
date: 2026-12-27T19:00:00+01:00
draft: true
translationKey: "ef-core-migration-history-audit"
slug: "ef-core-migration-history-audit"
description: "What __EFMigrationsHistory really tells us, how to detect schema drift, and what evidence an EF Core deployment should retain."
categories: ["EF Core through the eyes of a DBA", "SQL Server"]
tags: ["EF Core 10", "SQL Server 2022", "Migrations", "Auditing", "Schema Drift", "Extended Events", "Database DevOps"]
---

## The migration was applied. But what did it change?

Imagine a support ticket after an application deployment. The developer says the migration succeeded. The DBA checks the `__EFMigrationsHistory` table. Indeed, there is a new row.

The next day, a query that previously performed well starts taking considerably longer.

Can the administrator determine from that row whether an index was removed, a column type was changed, or a table was rebuilt during the deployment?

Not from the row alone. And this is where an interesting topic of collaboration between DBAs and .NET teams begins.

## 1. What does the migration history actually contain?

In the default configuration of the SQL Server provider for EF Core, migrations are recorded in the `__EFMigrationsHistory` table. Its name and schema can be customized.

```sql
SELECT MigrationId, ProductVersion
FROM dbo.__EFMigrationsHistory
ORDER BY MigrationId;
```

An illustrative, deliberately fictional result:

| MigrationId | ProductVersion |
|---|---|
| 20261203080000_InitialCreate | 10.0.15 |
| 20261203100000_AddCustomerIndex | 10.0.15 |
| 20261203120000_AddInvoiceStatus | 10.0.15 |

We know that the table contains three recorded migration identifiers and the corresponding EF Core product version values. In a standard identifier, the initial part is the timestamp when the migration identifier was **generated**, not when the migration ran on the server.

It contains no SQL text, scope of modified data, execution time, deployment login, object definitions before and after the change, or cryptographic hash of the artifact.

This is a deliberate mechanism for tracking migration state. EF Core uses it to decide which migrations it considers applied. An idempotent script also relies on this history. It does not, however, perform a complete reconstruction or comparison of the database schema.

## 2. We have the source code. What can we reconstruct?

Suppose the last migration included these operations:

```csharp
protected override void Up(MigrationBuilder migrationBuilder)
{
    migrationBuilder.AddColumn<int>(
        name: "Status",
        table: "Invoices",
        nullable: false,
        defaultValue: 0);

    migrationBuilder.CreateIndex(
        name: "IX_Invoices_Status",
        table: "Invoices",
        column: "Status");
}
```

We can locate the corresponding pinned commit and generate a SQL script between the specified migrations. This requires the correct project, DbContext, provider and EF tooling version:

```powershell
dotnet ef migrations script `
    20261203100000_AddCustomerIndex `
    20261203120000_AddInvoiceStatus `
    --output migration.sql
```

A script generated today shows the statements derived from the available source code and tools. It is not, in itself, evidence that the same artifact ran on production in the past. This is why it is worth archiving the exact file that was reviewed and handed over for deployment.

```powershell
Get-FileHash -Path ./migration.sql -Algorithm SHA256
```

A hash allows us to check the artifact's integrity later. It does not confirm that its statements ran or were committed.

## 3. We only have SQL Server. Let's check the actual state

Consider a migration that was recorded, followed by an administrator changing an index independently of the application. The history table may still look exactly the same, while the actual database state differs.

In the database concerned, we can read the current column definitions:

```sql
SELECT c.name AS ColumnName,
       t.name AS DataType,
       c.max_length,
       c.precision,
       c.scale,
       c.is_nullable,
       dc.definition AS DefaultDefinition
FROM sys.columns AS c
JOIN sys.types AS t
    ON t.user_type_id = c.user_type_id
LEFT JOIN sys.default_constraints AS dc
    ON dc.object_id = c.default_object_id
WHERE c.object_id = OBJECT_ID(N'dbo.Invoices', N'U')
ORDER BY c.column_id;
```

And the index definitions, including the key column order:

```sql
SELECT i.name AS IndexName,
       i.type_desc,
       i.is_unique,
       i.is_disabled,
       i.has_filter,
       i.filter_definition,
       ic.key_ordinal,
       ic.is_included_column,
       ic.is_descending_key,
       c.name AS ColumnName
FROM sys.indexes AS i
JOIN sys.index_columns AS ic
    ON ic.object_id = i.object_id
   AND ic.index_id = i.index_id
JOIN sys.columns AS c
    ON c.object_id = ic.object_id
   AND c.column_id = ic.column_id
WHERE i.object_id = OBJECT_ID(N'dbo.Invoices', N'U')
  AND i.index_id > 0
ORDER BY i.index_id, ic.key_ordinal, ic.index_column_id;
```

These are read-only examples that deliberately focus on a single sample table. Their results depend on metadata visibility permissions. A missing row does not always mean the object is missing. This is not a complete schema extractor.

We can confirm whether the expected column and index exist, but not who created them or when. The `modify_date` value from `sys.objects` does not solve the problem either. For a table or view, it may change, among other reasons, when an index is created or modified.

With two reliable schema snapshots, we can compare the states before and after a deployment. The difference describes changes in state, not necessarily their author, the sequence of operations, or all DML changes.

## 4. History, state and events are three sources of knowledge

| Mechanism | What it provides | Limitation |
|---|---|---|
| `__EFMigrationsHistory` | Recorded identifier and version | No statement text or execution time |
| Git, SQL artifact, SHA-256 | What was intended for deployment | No proof of execution |
| Schema snapshots / Schema Compare | Object state and differences | Does not reconstruct the complete sequence of operations |
| SQL Server Audit | Selected audited operations and identities | Depends on configuration, retention and scope; an event is not proof of COMMIT |
| Extended Events | Selected execution events, sessions and time | Depends on filters, configuration and event loss |
| DDL trigger | Information from `EVENTDATA()` for supported DDL events | Runs in the transaction; its record can be rolled back with the DDL |

Auditing or Extended Events must be configured before the event occurs. They cannot retroactively recover evidence that was never captured or was removed under the retention policy.

On SQL Server 2022, we can consider auditing changes to schema and database objects, for example through the `SCHEMA_OBJECT_CHANGE_GROUP` and `DATABASE_OBJECT_CHANGE_GROUP` action groups, together with a targeted XE session. The scope should be driven by requirements. Full SQL text or parameters may expose sensitive information, so telemetry access, the capture scope and retention require careful design.

## 5. Can a specific change be linked to a MigrationId?

This is an interesting architectural problem. EF Core typically records a migration after performing its operations. The completion of a SQL statement alone does not mean that the transaction was committed.

Imagine a deployment script running while a DBA rebuilds an index and a SQL Agent job modifies data. Correlating operations using time alone can misattribute unrelated changes to a migration.

A session identifier is not enough either: connections can be reused. A transaction identifier is useful, but migrations may execute some statements outside a transaction, for example through `migrationBuilder.Sql(..., suppressTransaction: true)`.

For controlled deployments, I therefore propose an explicit execution identifier, such as a `DeploymentId` assigned by the pipeline.

```sql
EXEC sys.sp_set_session_context
    @key = N'DeploymentId',
    @value = N'20261227T180000Z-LAB-001';

SELECT SESSION_CONTEXT(N'DeploymentId') AS DeploymentId;
```

This illustrates a correlation point, not a finished audit system. The identifier must be set on each relevant connection, managed when sessions are reused, and recorded separately by the selected evidence collection mechanism. A value in the session does not archive anything by itself. Any user can set their own session context, so it is not trustworthy without controlling how it is assigned.

## 6. A minimal deployment contract between DBA and .NET teams

Before deployment, it is worth agreeing on:

1. The deployment identifier, application version, commit, migration identifiers and hash of the approved artifact.
2. The target instance and database, migration state, and a snapshot of the expected objects before changes.
3. Start and end times (UTC), deployment account, status, errors, and transaction outcome where it can be verified.
4. Evidence from Audit/XE and a post-deployment state snapshot, along with integrity checks and validation of key data.
5. A separate status for partial deployments or situations that cannot be unambiguously correlated. Do not mark such cases as PASS.

For data migrations, checkpoints, row counts and reconciliation of business outcomes are also useful. A schema change does not by itself prove a successful backfill.

## 7. Next step: Migration Audit Lab

An experiment to explore: prepare an isolated SQL Server 2022 database, a small .NET 10 application with EF Core 10, two migrations (a column and an index), and a controlled change outside EF Core.

Then compare five scenarios: a successful deployment, a rollback, an operation outside a transaction, a manual schema change, and two different deployment sessions. In each scenario, assess what can be inferred from migration history, Audit, XE and a schema comparison.

The purpose of a future PoC would be to establish when correlation is unambiguous, when it is likely, and when it cannot be proven. This is a proposed laboratory, not results from tests already conducted. In the future, such a mechanism could complement SQLManiak.DBAMonitor.

## Summary

The history table answers the question: **which migration did EF Core record as applied?**

A DBA also needs to know what actually changed, when, by whom, what the transaction outcome was, and whether the database is now in the expected state.

Let's not abandon EF Core migrations. Let's complement them with a process that leaves evidence, so the history of a deployment can be reconstructed.

### Documentation

- [Microsoft Learn – Custom Migrations History Table](https://learn.microsoft.com/en-us/ef/core/managing-schemas/migrations/history-table)
- [Microsoft Learn – Applying Migrations](https://learn.microsoft.com/en-us/ef/core/managing-schemas/migrations/applying)
- [Microsoft Learn – Managing Migrations](https://learn.microsoft.com/en-us/ef/core/managing-schemas/migrations/managing)
- [Microsoft Learn – sys.objects](https://learn.microsoft.com/en-us/sql/relational-databases/system-catalog-views/sys-objects-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – SQL Server Audit action groups](https://learn.microsoft.com/en-us/sql/relational-databases/security/auditing/sql-server-audit-action-groups-and-actions?view=sql-server-ver16)
- [Microsoft Learn – Extended Events quickstart](https://learn.microsoft.com/en-us/sql/relational-databases/extended-events/quick-start-extended-events-in-sql-server?view=sql-server-ver16)
- [Microsoft Learn – sp_set_session_context](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-set-session-context-transact-sql?view=sql-server-ver16)
