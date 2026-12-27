---
title: "Orphaned Users in SQL Server – From sp_change_users_login to Login Migration Without Changing Passwords"
date: 2026-12-27T20:18:00+01:00
draft: true
translationKey: "sql-server-orphaned-users"
slug: "sql-server-orphaned-users"
description: "Why RESTORE does not transfer logins, how to diagnose mismatched SIDs, and how to migrate a SQL Server 2016 login to 2022 without knowing the password."
categories: ["SQL Server"]
tags: ["SQL Server","SQL Server 2022","DBA","Security","Migration","T-SQL"]
---

## The backup has been restored. Why does the application still fail?

Imagine a migration from SQL Server 2016 to SQL Server 2022. RESTORE completes successfully. The database is online, the tables are accessible, but the application still cannot connect. For example, error 18456 appears in the log.

The database contains a user named `apka`, but its login is missing on the destination instance, or someone has created a login with the same name and a different SID. The administrator does not know the password stored in the application's configuration. Must it be changed?

Not necessarily. First, let's establish what actually changed.

This article covers conventional SQL Server instances, particularly a 2016 → 2022 migration. Test state-changing commands in a lab first and run them in an approved maintenance window. The sample names are fictional.

## 1. Login, user and SID

| Element | Scope | Purpose |
|---|---|---|
| Login | Instance | Authentication and server access |
| User | Database | Database identity, roles and permissions |
| SID | Security identifier | Mapping between login and user |

The application authenticates to the instance using a login. Within a database, it obtains the identity of the user with the corresponding SID. The names may differ. A user database backup contains its database users and permissions but does not transfer the instance logins or their password hashes from `master`.

**Identical login names do not establish identical identities.** If we recreate a login without preserving its SID, the user may remain orphaned even when the password is identical.

## 2. Diagnosis: SID first, name second

I run the query in the restored database under an administrative account with full visibility of login metadata. An empty result means that no orphaned ordinary SQL users of this kind were detected; it does not automatically prove that all connections work.

```sql
USE [TwojaBaza];
GO

SELECT dp.name AS DatabaseUser,
       dp.sid AS UserSID,
       dp.authentication_type_desc
FROM sys.database_principals AS dp
WHERE dp.type = 'S'
  AND dp.authentication_type_desc = 'INSTANCE'
  AND dp.principal_id > 4
  AND NOT EXISTS
  (
      SELECT 1
      FROM sys.server_principals AS sp
      WHERE sp.sid = dp.sid
        AND sp.type = 'S'
  );
```

The filter covers SQL users authenticated by the instance. It excludes `dbo`, `guest`, `INFORMATION_SCHEMA`, `sys`, contained and WITHOUT LOGIN users, and Windows identities. With restricted metadata visibility, an existing login may appear to be missing.

Next, on the destination instance, I check the expected login name and the user's SID. Enter the actual SID returned by the previous query. This is not a password hash.

```sql
USE [master];
GO
DECLARE @LoginName sysname = N'apka';
DECLARE @UserSID varbinary(85) = NULL; -- Fill in the SID from the database.

IF @UserSID IS NULL
    THROW 50001, 'Provide the database user SID.', 1;

SELECT name, type_desc, sid, is_disabled,
       default_database_name, default_language_name
FROM sys.server_principals
WHERE name = @LoginName OR sid = @UserSID;
```

No rows means neither the name nor the SID was found. A login with the expected name but a different SID is a conflict requiring investigation. A login with the correct SID under another name may already be mapped correctly, but the application still needs the correct name for authentication. If the same SID appears under another name or an unexpected principal type, I do not blindly create a second login.

## 3. The historical solution: sp_change_users_login

Two commands often appear in older administration scripts:

```sql
USE [TwojaBaza];
GO
EXEC sys.sp_change_users_login 'Report';
-- Historical example only:
-- EXEC sys.sp_change_users_login 'Auto_Fix', 'apka';
```

`Report` identifies orphaned SQL users. `Auto_Fix` tries to map a user to a login of the same name; if the login does not exist, creating it requires a password. It cannot retrieve the previous password. There was also an `Update_One` option for mapping a user to a selected login.

The procedure is deprecated. In new runbooks I use catalog queries and `ALTER USER`. I do not run `Auto_Fix` indiscriminately in production.

## 4. The modern repair: ALTER USER

If the correct login already exists and we have verified that it represents the same application identity, we can repair the mapping:

```sql
USE [TwojaBaza];
GO
ALTER USER [apka] WITH LOGIN = [apka];
```

The command changes the user's SID to match the login's SID. The existing user, database role memberships and assigned permissions remain. It does not change the login password. If another principal is already mapped to that SID, investigate the conflict first rather than automatically dropping users or logins.

### Generating repair proposals

The following script makes no changes. It proposes commands for orphaned users where an enabled SQL login has the same name, excluding logins already mapped to another principal in the database.

```sql
USE [TwojaBaza];
GO

SELECT dp.name AS DatabaseUser,
       sp.name AS CandidateLogin,
       dp.sid AS UserSID,
       sp.sid AS LoginSID,
       N'ALTER USER ' + QUOTENAME(dp.name)
       + N' WITH LOGIN = ' + QUOTENAME(sp.name) + N';' AS ReviewCommand
FROM sys.database_principals AS dp
JOIN sys.server_principals AS sp
  ON sp.name COLLATE DATABASE_DEFAULT = dp.name
 AND sp.type = 'S'
 AND sp.is_disabled = 0
WHERE dp.type = 'S'
  AND dp.authentication_type_desc = 'INSTANCE'
  AND dp.principal_id > 4
  AND NOT EXISTS
      (SELECT 1 FROM sys.server_principals AS p
       WHERE p.sid = dp.sid AND p.type = 'S')
  AND NOT EXISTS
      (SELECT 1 FROM sys.database_principals AS p
       WHERE p.sid = sp.sid);
```

Name comparison uses the database collation. On an instance with a different collation, it may return multiple candidates or miss the expected one. This is a manual review aid, not identity proof or an automatic repair. I approve each mapping separately with the application owner.

## 5. Missing login, unknown password: preserve the SID and hash

If the source instance is still available, an authorized DBA can transfer an existing SQL login without reading the clear-text password. SQL Server 2016 and 2022 use a supported salted SHA-512 hash format. For other version pairs, verify format compatibility; SQL Server 2025 introduces PBKDF, so backward compatibility must not be assumed.

Microsoft describes a supported approach in KB 918992, including the `sp_help_revlogin` generator. It is not a built-in procedure; it is a script supplied in the documentation. Below is a narrower variant for **one approved application login**.

### Step A. On the source

I confirm that the source login SID matches the user in the restored database. Reading the password hash requires appropriate permissions (including CONTROL SERVER on SQL Server 2016; VIEW ANY CRYPTOGRAPHICALLY SECURED DEFINITION or a suitably privileged context on SQL Server 2022). I do not grant these privileges to the application account.

The script generates confidential command text and basic metadata; it does not perform the migration. The login is prepared in a disabled state so access restrictions can be restored before activation. It excludes the built-in `sa` login.

```sql
USE [master];
GO
DECLARE @LoginName sysname = N'apka';

IF NOT EXISTS
(
    SELECT 1
    FROM sys.sql_logins
    WHERE name = @LoginName
      AND principal_id > 1
      AND password_hash IS NOT NULL
)
    THROW 50002, 'Login or password hash is unavailable.', 1;

SELECT name AS SourceLogin,
       sid AS SourceSID,
       default_database_name,
       default_language_name,
       is_disabled,
       is_policy_checked,
       is_expiration_checked,
       LOGINPROPERTY(name, 'IsLocked') AS IsLocked,
       LOGINPROPERTY(name, 'IsExpired') AS IsExpired,
       N'CREATE LOGIN ' + QUOTENAME(name)
       + N' WITH PASSWORD = '
       + CONVERT(nvarchar(max), password_hash, 1) + N' HASHED'
       + N', SID = ' + CONVERT(nvarchar(max), sid, 1)
       + N', DEFAULT_DATABASE = [master]'
       + N', CHECK_POLICY = '
       + CASE WHEN is_policy_checked = 1 THEN N'ON' ELSE N'OFF' END
       + N', CHECK_EXPIRATION = '
       + CASE WHEN is_expiration_checked = 1 THEN N'ON' ELSE N'OFF' END
       + N';'
       + N' ALTER LOGIN ' + QUOTENAME(name) + N' DISABLE;'
       AS RestrictedMigrationScript
FROM sys.sql_logins
WHERE name = @LoginName
  AND principal_id > 1
  AND password_hash IS NOT NULL;
```

**The result contains a sensitive password hash.** I do not copy it into a ticket, email, public repository or training materials. It must travel through an approved, protected channel with restricted access and retention.

### Step B. On the destination

I recheck name and SID conflicts on the destination instance (the query in section 2, after verifying the source SID matches the database user). If the login is missing and its identity is verified, I run the generated command on the destination in a controlled maintenance window. The following example contains placeholders only and cannot be executed as written.

```sql
-- Illustrative syntax only. The hex values are placeholders.
CREATE LOGIN [apka]
WITH PASSWORD = 0x... HASHED,
     SID = 0x...,
     DEFAULT_DATABASE = [master],
     CHECK_POLICY = ON,
     CHECK_EXPIRATION = OFF;
ALTER LOGIN [apka] DISABLE;
```

I execute CREATE and DISABLE in one controlled transaction with error handling and rollback so an unverified enabled login is not left behind. The `master` default database allows preparation before the destination database becomes available. I then restore the agreed default database, language, server role memberships and instance permissions, including any DENY CONNECT SQL. I do not copy excessive privileges.

A hash does not restore the full password history, lockout state, password expiration date, requirement to change the password, credential mapping or server permissions. If the source login is disabled, locked, expired or denied access, I do not activate it as a side effect of migration. Otherwise activation requires approval after verification. When the SID matches, no additional ALTER USER is necessary.

## 6. What if the login already exists?

| Destination situation | Action |
|---|---|
| Neither name nor SID exists | Migrate the approved login with its hash and SID |
| SID matches, name differs | Confirm mapping and the name used by the application |
| Name matches, SID differs | Verify identity and dependencies; consider ALTER USER |
| SID matches, authentication fails | Check password, login state, authentication mode and log |
| No source or protected copy of the hash | Agree on a new password and update app configuration |

I do not run DROP LOGIN just to resolve a name collision. That login may serve other databases or SQL Agent jobs, hold server permissions or own objects. Changing its password could interrupt other applications.

## 7. Verification: mapping is not a login test

After the changes I check the user's status in the restored database.

```sql
USE [TwojaBaza];
GO

SELECT dp.name AS DatabaseUser,
       dp.sid AS DatabaseSID,
       sp.name AS ServerLogin,
       sp.sid AS ServerSID,
       sp.is_disabled,
       CASE
         WHEN sp.sid IS NULL THEN 'ORPHANED'
         WHEN sp.is_disabled = 1 THEN 'LOGIN_DISABLED'
         ELSE 'SID_OK'
       END AS MappingStatus
FROM sys.database_principals AS dp
LEFT JOIN sys.server_principals AS sp
    ON dp.sid = sp.sid AND sp.type = 'S'
WHERE dp.name = N'apka'
  AND dp.type = 'S'
  AND dp.authentication_type_desc = 'INSTANCE';
```

No row means the expected ordinary SQL user was not found. `ORPHANED` means the matching login is absent. `LOGIN_DISABLED` indicates an existing mapping to a disabled login. `SID_OK` confirms only the SID match and absence of the disabled flag.

The final test requires a real, new application connection (not reusing an existing pooled connection) with authorized credentials. From that authorized session, we can check the context:

```sql
SELECT ORIGINAL_LOGIN() AS OriginalLogin,
       SUSER_SNAME() AS CurrentLogin,
       USER_NAME() AS DatabaseUser,
       DB_NAME() AS CurrentDatabase;
```

I also verify a representative business operation with the minimum required privileges. If error 18456 occurs, I inspect its state in the SQL Server Error Log and check, among other things, mixed-mode authentication, the password, login status, CONNECT SQL and default database availability. Not every 18456 is caused by an orphaned user. EXECUTE AS LOGIN can help check authorization but does not prove that the password or actual authentication is valid.

## 8. Windows accounts and HA environments

For Windows identities, there is no SQL password hash to migrate. For the same domain identity, a login can be created as follows:

```sql
CREATE LOGIN [DOMENA\apka] FROM WINDOWS;
```

I check the SID and group memberships. A move to another domain requires an identity mapping plan. Contained users follow a different process and are outside the generator's scope.

In Always On Availability Groups, logins are instance-level objects and must be prepared on each replica where the application needs to authenticate after failover. In SQL Server FCI, the nodes run the same instance and its system databases; we do not create a separate set of logins on each FCI node. Moving a database to another FCI instance still requires login verification.

## 9. DBA checklist

- [ ] Identify users and logins; verify SIDs and authentication types.
- [ ] Determine whether the job is mapping repair or login migration.
- [ ] Check name and SID conflicts and dependencies in other databases and SQL Agent.
- [ ] Transfer approved logins with SIDs and hashes without exposing hashes.
- [ ] Restore appropriate access restrictions, roles, permissions and defaults.
- [ ] Approve necessary ALTER USER commands and login activation.
- [ ] Perform a real application connection and representative operation.
- [ ] Verify failover behavior where relevant.
- [ ] Secure or dispose of temporary files containing hashes in accordance with policy.

## Conclusion

Repairing an orphaned user and migrating a login are distinct operations. ALTER USER repairs the mapping but does not recover the password. Transferring a login with its SID and a compatible hash preserves existing credentials without knowing the clear-text password, provided access is correctly configured.

**A good SQL Server migration covers not only data, but also identity and access to data.**

## Microsoft documentation

- [Troubleshoot orphaned users](https://learn.microsoft.com/en-us/sql/sql-server/failover-clusters/troubleshoot-orphaned-users-sql-server?view=sql-server-ver16)
- [Transfer logins and passwords between instances (KB 918992)](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/security/transfer-logins-passwords-between-instances)
- [sys.sql_logins](https://learn.microsoft.com/en-us/sql/relational-databases/system-catalog-views/sys-sql-logins-transact-sql?view=sql-server-ver16)
- [ALTER USER](https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-user-transact-sql?view=sql-server-ver16)
- [CREATE LOGIN](https://learn.microsoft.com/en-us/sql/t-sql/statements/create-login-transact-sql?view=sql-server-ver16)
- [sys.sp_change_users_login](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-change-users-login-transact-sql?view=sql-server-ver16)
- [Metadata Visibility Configuration](https://learn.microsoft.com/en-us/sql/relational-databases/security/metadata-visibility-configuration?view=sql-server-ver16)
