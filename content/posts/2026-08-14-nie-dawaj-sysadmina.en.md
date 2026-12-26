---
title: "Do Not Grant Sysadmin. Design Permissions in SQL Server"
date: 2026-08-14T00:01:00+02:00
slug: "design-sql-server-permissions-without-sysadmin"
description: "How to design SQL Server permissions according to least privilege instead of granting sysadmin whenever an access problem arises."
category: "Friday Miscellany"
tags:
  - SQL Server
  - security
  - sysadmin
  - least privilege
  - permissions
  - SQL Server Agent
draft: false
---

# Do Not Grant Sysadmin. Design Permissions in SQL Server

SQL Server has one role that can solve almost any permissions problem.

`sysadmin`.

A user cannot create a database?

Let's grant `sysadmin`.

A job refuses to start?

Let's grant `sysadmin`.

A deployment fails?

Let's grant `sysadmin`.

Technically, the problem often disappears. Unfortunately, much of our control over security disappears with it.

`sysadmin` should not be the answer to every `permission denied` message. It should be a deliberate administrative decision.

> `sysadmin` is not a solution to a permissions problem. Very often it is simply a decision to abandon permission design.

In this article I will show a different approach: start with the actual operations the account must perform, and only then choose the corresponding roles and permissions.

## The problem: a service account needs "a lot of permissions"

Suppose we have a deployment account. It must:

* create databases,
* perform basic instance diagnostics,
* create and run SQL Server Agent jobs,
* perform specific administrative tasks,
* perform deployments in the future, for example to SSISDB,
* but it should not administer the entire instance.

The simplest solution looks like this:

```sql
ALTER SERVER ROLE [sysadmin]
ADD MEMBER [SQLDeployDemo];
```

And everything starts working.

The problem is that the account now has far more capabilities than it actually needs.

It can manage the entire instance.

It can change configuration.

It can manage logins.

It can take control of access to databases.

It can perform administrative operations that have nothing to do with its task.

This is no longer a solution to a permissions problem. It is a bypass of the security model.

## Do not start with the role

The most important change in thinking is very simple.

Do not start by asking:

> Which role should I grant the user?

Start by asking:

> Exactly which operations must this user perform?

Only then map them to:

* server permissions,
* server roles,
* database roles,
* roles in `msdb`,
* SQL Server Agent Proxy,
* permissions in SSISDB,
* custom server roles.

This is the essence of **least privilege**.

An account should have exactly the rights it needs to do its work.

No less.

No more.

## Demo without a domain

We do not need Active Directory to demonstrate the mechanism.

An ordinary SQL Server login will suffice.

```sql
USE [master];
GO

CREATE LOGIN [SQLDeployDemo]
WITH

    PASSWORD = N'SQL-Demo-Only!2026',
    CHECK_POLICY = OFF,
    CHECK_EXPIRATION = OFF
;
GO
```

Let's check whether the account is a member of `sysadmin`.

```sql
SELECT
    IS_SRVROLEMEMBER
    (
        N'sysadmin',
        N'SQLDeployDemo'
    ) AS IsSysadmin;
GO
```

Expected result:

```text
0
```

And that is precisely the state we want to preserve.

## The account needs to create databases

An account that must create databases does not automatically need `sysadmin`.

We can use the role:

```sql
ALTER SERVER ROLE [dbcreator]
ADD MEMBER [SQLDeployDemo];
GO
```

The account can now create databases, but it still does not control the entire instance.

## Custom server role

Suppose the account also needs basic diagnostic access.

We can create a custom server role:

```sql
CREATE SERVER ROLE [DeployOperators];
GO
```

Then grant it specific permissions:

```sql
GRANT VIEW SERVER STATE
TO [DeployOperators];
GO

GRANT VIEW ANY DATABASE
TO [DeployOperators];
GO
```

And add the account to that role:

```sql
ALTER SERVER ROLE [DeployOperators]
ADD MEMBER [SQLDeployDemo];
GO
```

We can now check membership:

```sql
SELECT
    MemberPrincipal.name AS MemberName,
    RolePrincipal.name AS ServerRole
FROM sys.server_role_members AS RoleMember
INNER JOIN sys.server_principals AS RolePrincipal
    ON RolePrincipal.principal_id =
       RoleMember.role_principal_id
INNER JOIN sys.server_principals AS MemberPrincipal
    ON MemberPrincipal.principal_id =
       RoleMember.member_principal_id
WHERE MemberPrincipal.name = N'SQLDeployDemo'
ORDER BY RolePrincipal.name;
GO
```

We should see:

```text
dbcreator
DeployOperators
```

We will not see:

```text
sysadmin
```

That is exactly the point.

## Positive test: the user can do what is required

Let's switch the security context.

```sql
EXECUTE AS LOGIN = N'SQLDeployDemo';
GO
```

Check which identity we are currently using:

```sql
SELECT
    ORIGINAL_LOGIN() AS OriginalLogin,
    SUSER_SNAME() AS CurrentLogin;
GO
```

Now perform the operation the account actually needs to perform:

```sql
CREATE DATABASE [DemoDeploymentDatabase];
GO
```

If everything is configured correctly, the database will be created.

Return to the previous context:

```sql
REVERT;
GO
```

This is the first test of the security model.

**An allowed operation should succeed.**

## Negative test: the user cannot cross the boundary

But that is only half of the test.

A good permissions model should also demonstrate that a user **cannot do something they should not be able to do**.

Switch contexts again:

```sql
EXECUTE AS LOGIN = N'SQLDeployDemo';
GO
```

Try adding the account to `sysadmin`:

```sql
BEGIN TRY

    ALTER SERVER ROLE [sysadmin]
    ADD MEMBER [SQLDeployDemo];

END TRY
BEGIN CATCH

    PRINT 'OCZEKIWANY BŁĄD:';
    PRINT ERROR_MESSAGE();

END CATCH;
GO
```

Return:

```sql
REVERT;
GO
```

And check again:

```sql
SELECT
    IS_SRVROLEMEMBER
    (
        N'sysadmin',
        N'SQLDeployDemo'
    ) AS IsSysadmin;
GO
```

The result should still be:

```text
0
```

This is exactly the model we are looking for.

The account can perform the required operation. It cannot cross the boundary we designed for it.

## Check effective permissions

When designing security, it is useful not only to analyze assigned roles but also to check effective permissions.

SQL Server provides, among other mechanisms:

```sql
EXECUTE AS LOGIN = N'SQLDeployDemo';
GO

SELECT
    permission_name
FROM sys.fn_my_permissions
(
    NULL,
    N'SERVER'
)
ORDER BY permission_name;
GO

REVERT;
GO
```

This is a useful way to determine what the account can actually do after accounting for role membership and directly granted permissions.

## SQL Server Agent does not require sysadmin either

Another common argument is:

> The account must manage jobs, so it needs sysadmin.

It doesn't.

SQL Server Agent has its own security model. Three basic roles are available in `msdb`:

```text
SQLAgentUserRole
SQLAgentReaderRole
SQLAgentOperatorRole
```

Each provides a different level of access.

For the demo, create a user:

```sql
USE [msdb];
GO

CREATE USER [SQLDeployDemo]
FOR LOGIN [SQLDeployDemo];
GO
```

Then add it to:

```sql
ALTER ROLE [SQLAgentOperatorRole]
ADD MEMBER [SQLDeployDemo];
GO
```

We can check membership:

```sql
SELECT
    DatabasePrincipal.name AS UserName,
    DatabaseRole.name AS RoleName
FROM sys.database_role_members AS RoleMember
INNER JOIN sys.database_principals AS DatabaseRole
    ON DatabaseRole.principal_id =
       RoleMember.role_principal_id
INNER JOIN sys.database_principals AS DatabasePrincipal
    ON DatabasePrincipal.principal_id =
       RoleMember.member_principal_id
WHERE DatabasePrincipal.name = N'SQLDeployDemo';
GO
```

This still does not turn our user into the administrator of the entire instance.

## Creating a job without sysadmin

Switch the context to the demo account:

```sql
USE [msdb];
GO

EXECUTE AS LOGIN = N'SQLDeployDemo';
GO
```

Create a simple job:

```sql
EXEC dbo.sp_add_job
    @job_name = N'DEMO - Least Privilege',
    @enabled = 1,
    @description =
        N'Job utworzony przez użytkownika bez sysadmin.';
GO
```

Add a step:

```sql
EXEC dbo.sp_add_jobstep
    @job_name = N'DEMO - Least Privilege',
    @step_name = N'Test T-SQL',
    @subsystem = N'TSQL',
    @database_name = N'master',
    @command = N'
        SELECT
            @@SERVERNAME AS ServerName,
            SUSER_SNAME() AS LoginName,
            SYSDATETIME() AS ExecutionTime;
    ';
GO
```

Assign the job to the local server:

```sql
EXEC dbo.sp_add_jobserver
    @job_name = N'DEMO - Least Privilege';
GO
```

Return to the previous context:

```sql
REVERT;
GO
```

Now check the job owner:

```sql
SELECT
    j.name AS JobName,
    SUSER_SNAME(j.owner_sid) AS JobOwner,
    j.enabled,
    j.description
FROM msdb.dbo.sysjobs AS j
WHERE j.name = N'DEMO - Least Privilege';
GO
```

This gives us another example of an administrative operation that can be performed without granting complete control of the instance.

## What about PowerShell and CmdExec?

Here we encounter an important boundary.

A `TSQL` step operates within SQL Server's mechanisms.

But SQL Server Agent can also run:

* PowerShell,
* CmdExec,
* SSIS,
* other subsystems.

Such operations may extend beyond the SQL Server engine itself.

This is where the following come into play:

* **Credential**,
* **SQL Server Agent Proxy**.

The arrangement looks approximately like this:

```text
Login SQL
   |
   v
SQL Server Agent
   |
   v
Proxy
   |
   v
Credential
   |
   v
konto systemu operacyjnego
```

Instead of:

```text
Login
   |
   v
sysadmin
   |
   v
wszystko
```

A proxy allows us to control who can run a particular subsystem and under which system identity.

This is a much better model than expanding user permissions simply to make a job run.

## SSISDB also has its own security model

A similar situation arises with SSIS.

If we use the Integration Services Catalog, we should not automatically assume:

> SSIS deployment = sysadmin.

SSISDB has its own permissions model.

We can distinguish between:

* catalog administrators,
* people who deploy projects,
* operators who execute packages,
* users with access only to selected folders or projects.

We return to the same principle.

We do not ask:

> What is the most powerful role I can grant?

We ask:

> Which specific operation does this account need?

## Be careful with securityadmin

In these scenarios, another role often comes up:

```text
securityadmin
```

It must be approached with caution.

An account that needs to manage security does not automatically need to manage all the security of an instance.

Sometimes better solutions include:

* a custom server role,
* specific `GRANT` statements,
* database roles,
* certificate-signed procedures,
* separation of duties.

The more powerful a fixed role is, the more carefully its actual capabilities should be analyzed.

## Test security in both directions

This is one of the most important rules of the entire process.

Very often we only test:

> Can the user perform the operation?

That is not enough. We should test two cases.

### Positive test

The allowed operation should work.

For example:

```sql
CREATE DATABASE [DemoDeploymentDatabase];
```

### Negative test

The forbidden operation should fail.

For example:

```sql
ALTER SERVER ROLE [sysadmin]
ADD MEMBER [SQLDeployDemo];
```

Only when both cases behave as expected can we say that the security boundary is working correctly.

## How to design permissions step by step

A simple process can be used.

### 1. Identify operations

Example:

```text
CREATE DATABASE
VIEW SERVER STATE
CREATE JOB
START JOB
DEPLOY SSIS PROJECT
```

### 2. Determine the scope

Does the operation apply to:

* the entire instance,
* a single database,
* `msdb`,
* SSISDB,
* the operating system?

### 3. Choose the mechanism

It might be:

* a specific `GRANT`,
* a fixed server role,
* a custom server role,
* a database role,
* a SQL Server Agent role,
* a proxy,
* a credential,
* a certificate.

### 4. Grant the minimum set of permissions

No more than necessary.

### 5. Perform a positive test

Check whether the account can do its job.

### 6. Perform a negative test

Check whether it cannot do anything beyond its remit.

### 7. Document the model

Six months from now it should be clear:

* why the account has a particular permission,
* what it is used for,
* which operations are allowed,
* which operations should remain forbidden.

## Complete demo

The following script brings together the basic configuration of the demonstration environment.

```sql
USE [master];
GO

CREATE LOGIN [SQLDeployDemo]
WITH

    PASSWORD = N'SQL-Demo-Only!2026',
    CHECK_POLICY = OFF,
    CHECK_EXPIRATION = OFF
;
GO

ALTER SERVER ROLE [dbcreator]
ADD MEMBER [SQLDeployDemo];
GO

CREATE SERVER ROLE [DeployOperators];
GO

GRANT VIEW SERVER STATE
TO [DeployOperators];
GO

GRANT VIEW ANY DATABASE
TO [DeployOperators];
GO

ALTER SERVER ROLE [DeployOperators]
ADD MEMBER [SQLDeployDemo];
GO

USE [msdb];
GO

CREATE USER [SQLDeployDemo]
FOR LOGIN [SQLDeployDemo];
GO

ALTER ROLE [SQLAgentOperatorRole]
ADD MEMBER [SQLDeployDemo];
GO
```

Positive test:

```sql
USE [master];
GO

EXECUTE AS LOGIN = N'SQLDeployDemo';
GO

CREATE DATABASE [DemoDeploymentDatabase];
GO

REVERT;
GO
```

Negative test:

```sql
EXECUTE AS LOGIN = N'SQLDeployDemo';
GO

BEGIN TRY

    ALTER SERVER ROLE [sysadmin]
    ADD MEMBER [SQLDeployDemo];

END TRY
BEGIN CATCH

    PRINT 'OCZEKIWANY BŁĄD:';
    PRINT ERROR_MESSAGE();

END CATCH;
GO

REVERT;
GO
```

Finally, check the state:

```sql
SELECT
    N'SQLDeployDemo' AS LoginName,
    IS_SRVROLEMEMBER
    (
        N'sysadmin',
        N'SQLDeployDemo'
    ) AS IsSysadmin,
    IS_SRVROLEMEMBER
    (
        N'dbcreator',
        N'SQLDeployDemo'
    ) AS IsDbCreator;
GO
```

Expected result:

```text
LoginName       IsSysadmin   IsDbCreator
--------------- ------------ -----------
SQLDeployDemo   0            1
```

And this result best summarizes the entire approach.

The account has the permission it needs.

It does not have full control of the instance.

## Summary

`sysadmin` is convenient.

If an account cannot do something, a single statement can remove the problem:

```sql
ALTER SERVER ROLE [sysadmin]
ADD MEMBER [...];
```

But an administrator's task should not merely be to reach the point where:

> it works.

We should also know:

> why it works and what else the user can do.

So instead of treating `sysadmin` as a cure for every `permission denied`, break the requirements down into specific operations.

Creating databases?

Grant the appropriate database creation permissions.

Diagnostics?

Grant specific diagnostic permissions.

SQL Server Agent?

Use the `msdb` security model.

PowerShell or CmdExec?

Use a proxy and credential.

SSISDB?

Use the catalog's security model.

Only when the account really needs full control of the instance does `sysadmin` become a justified choice.

Well-designed security is not about letting a user do everything.

It is about allowing the user to do **exactly what they need — and nothing more**.

> Define the operation first. Then design access. Never the other way around.
