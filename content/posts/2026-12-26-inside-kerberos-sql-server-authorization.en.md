---
title: "Inside Kerberos #4 — Kerberos knows who you are; SQL Server decides what you may do"
date: 2026-12-26T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-sql-server-authorization"
description: "Inside Kerberos #4 — Kerberos knows who you are; SQL Server decides what you may do"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "Active Directory", "SQL Server 2022"]
---

## A ticket is not a login

The KDC does not inspect sys.server_principals. Once Windows accepts the ticket, it supplies the security context, including the user SID and group information derived in part from the Privilege Attribute Certificate (PAC). SQL Server builds its login token and evaluates instance, database and object permissions.

![Authentication and authorization](/images/inside-kerberos/04-authorization.svg)

An ordinary user may connect through an AD group even without an individual SQL login. ORIGINAL_LOGIN() still identifies the user. DENY can restrict permissions obtained through other groups, subject to exceptions such as sysadmin. Error 18456 alone does not establish the cause: examine its State and description in the SQL Server Error Log.

## Lab

In an isolated domain, create the group FIRMA\KerberosLabReaders, add KerberosLabUser, and refresh the user's logon session. As administrator on SQL A, create the dedicated objects only if they do not already exist.

```sql
CREATE LOGIN [FIRMA\KerberosLabReaders] FROM WINDOWS;
GO
CREATE DATABASE KerberosLab;
GO
USE KerberosLab;
CREATE USER [FIRMA\KerberosLabReaders] FOR LOGIN [FIRMA\KerberosLabReaders];
CREATE TABLE dbo.Probe(Id int PRIMARY KEY);
INSERT dbo.Probe VALUES (1);
GRANT SELECT ON dbo.Probe TO [FIRMA\KerberosLabReaders];
GO
```

Connect as the ordinary user and run the following. Expect SELECT to succeed and INSERT to be denied if no other grants exist. An ordinary account without an eligible login or group may obtain a ticket but fail SQL login. Membership changes do not immediately update all active sessions. **KCD does not grant SELECT.** Kerberos Constrained Delegation (KCD), covered next, permits a service to represent the user to selected services, not to read their data.

```sql
SELECT ORIGINAL_LOGIN(), SUSER_SNAME(), USER_NAME();
SELECT name,type,usage,sid FROM sys.login_token;
SELECT name,type,usage,sid FROM sys.user_token;
SELECT HAS_PERMS_BY_NAME(NULL,NULL,'CONNECT SQL');
SELECT * FROM dbo.Probe;
```

[Next episode](/en/posts/2027-01-02-inside-kerberos-double-hop/)

[Full lab guide and scripts](https://github.com/marcinpytlik/SQLManiak/tree/docs/inside-kerberos-series/labs/InsideKerberos). Expected results only; lab execution pending.
