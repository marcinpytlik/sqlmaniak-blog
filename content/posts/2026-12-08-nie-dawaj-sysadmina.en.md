---
title: "Don't Grant sysadmin — A Practical Approach to SQL Server Permissions"
date: 2026-12-08T08:00:00+01:00
slug: dont-grant-sysadmin
description: "How to limit SQL Server permissions according to the principle of least privilege, and why sysadmin should not be the default solution."
tags: [SQLServer, Security, Permissions, Sysadmin, DBA]
categories: [SQL Server]
draft: false
---

“Let's give them sysadmin so it works.”

That is one of the most expensive sentences in SQL Server administration.

## Who has sysadmin?

```sql
SELECT
    sp.name,
    sp.type_desc
FROM sys.server_role_members AS srm
JOIN sys.server_principals AS sr
    ON sr.principal_id = srm.role_principal_id
JOIN sys.server_principals AS sp
    ON sp.principal_id = srm.member_principal_id
WHERE sr.name = N'sysadmin'
ORDER BY sp.name;
```

Every entry on this list should have a justification.

## Start with the requirement

Instead of asking “Which role should I grant?”, ask: “Which operation does the user or application need to perform?”

## Permission to execute procedures

```sql
GRANT EXECUTE ON OBJECT::dbo.usp_ProcessOrder
TO [AppUser];
```

## Read access to a single table

```sql
GRANT SELECT ON OBJECT::dbo.Customers
TO [ReportingUser];
```

You do not always need `db_datareader` for the entire database.

## Custom roles

```sql
CREATE ROLE [reporting_reader];
GO
GRANT SELECT ON SCHEMA::reporting TO [reporting_reader];
GO
ALTER ROLE [reporting_reader] ADD MEMBER [DOMAIN\User];
```

## Summary

`sysadmin` should not be a shortcut for solving permission problems.

A level-headed DBA grants exactly the permissions needed — and can explain why.