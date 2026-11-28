---
title: "Inside Kerberos #10 — The Authentication Lab"
date: 2027-02-06T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-authentication-lab"
description: "Inside Kerberos #10 — The Authentication Lab"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "ASP.NET Core", "SQL Server 2022", "SqlClient", "Connection Pooling"]
---

## 1. Lab goal

After nine episodes we examine what SQL Server 2022 actually sees. An ASP.NET Core 10 application using Microsoft.Data.SqlClient provides three profiles: sql, service and delegate. The code is in [AuthenticationLab](https://github.com/marcinpytlik/SQLManiak/tree/master/labs/InsideKerberos/AuthenticationLab). This is an isolated educational lab, not a production product.

![Lab architecture](/images/inside-kerberos/10-lab-en.svg)

## 2. Three profiles

| Profile | Opening context | Expected login | Expected auth_scheme |
|---|---|---|---|
| sql | SQL login | AppSqlLogin10 | SQL |
| service | Process A | FIRMA\aplikacja | KERBEROS |
| delegate | User token | FIRMA\marcin | KERBEROS |

Local mode only allows the sql profile on loopback. In domain mode all endpoints require Windows Authentication through Negotiate. Windows and valid SPNs are required, plus effective delegation for delegate. These are expected, not measured, results. NTLM may occur in service mode depending on configuration. Protocol Transition, RBCD and Entra are not implemented as profiles; they require separate environments.

## 3. Database preparation

On an isolated instance run setup/01-CreateLab.sql with sqlcmd -b. The script creates KerberosAuthLab10, dbo.Probe and LabReader. Create dedicated logins and map them to the role; never use sa. A trusted SQL certificate with a matching name is required. SQL Authentication requires Mixed Mode. See the application README for secret configuration.

```sql
USE KerberosAuthLab10;
CREATE USER [AppSqlLogin10] FOR LOGIN [AppSqlLogin10];
ALTER ROLE LabReader ADD MEMBER [AppSqlLogin10];
```

These commands require a previously created dedicated login. The role has SELECT and explicit DENY INSERT, UPDATE, DELETE on dbo.Probe.

## 4. Start the application

From AuthenticationLab, after configuring ConnectionStrings__Sql according to the README:

```powershell
dotnet build
dotnet run --no-build --no-launch-profile --urls http://localhost:5080
```

Open http://localhost:5080. Choose sql and run the probe. Toggle pooling. The application accepts neither arbitrary SQL nor client-supplied connection strings. A process environment secret is acceptable for an isolated lab but is not a production vault.

## 5. Domain mode

On Windows A run the process as FIRMA\aplikacja, set Lab__DomainMode=true and ConnectionStrings__Windows with Integrated Security=True. Configure HTTPS with a trusted certificate, the HTTP SPN for the actual acceptor and SQL SPN MSSQLSvc/SQLB.firma.pl:1313 on the proper service account. Map the application account and designated user or group to LabReader. Configure classic KCD only for the target SPN as in episode 8. Restrict lab access to authorized users. Do not use an unverified reverse proxy for Negotiate.

The delegate profile opens, queries and disposes within WindowsIdentity.RunImpersonatedAsync. Without a suitable token or effective delegation the connection may fail. Do not weaken account protection policies.

## 6. What do we observe?

```sql
SELECT ORIGINAL_LOGIN() AS OriginalLogin, SUSER_SNAME() AS SecurityContext,
       CONNECTIONPROPERTY('auth_scheme') AS AuthScheme,
       SESSION_CONTEXT(N'BusinessUser') AS BusinessUser;
```

The application also returns request, process and execution identities, impersonation level, SPID, ClientConnectionId, open time, row count and CanInsert. BusinessUser is set by a parameterized command after each logical open; in anonymous local mode it remains NULL. It is not proof of SQL authentication. CanInsert is a permission check, not an actual write attempt.

## 7. Connection pooling

Each probe opens and disposes three logical connections. Repeat with pooling=true and false. Compare SPID and ClientConnectionId; reuse is not guaranteed, and SPID alone may be reassigned. Open times are observations, not a benchmark. SqlClient separates pools by factors including connection string and Windows identity. Different users in delegate mode may have separate pools.

## 8. Smoke test and conclusions

```powershell
./Invoke-SmokeTest.ps1 -ExpectedLogin AppSqlLogin10 -ExpectedAuth SQL
./Invoke-SmokeTest.ps1 -BaseUri https://aplikacja.firma.pl -Mode service -ExpectedLogin 'FIRMA\aplikacja' -ExpectedAuth KERBEROS -UseDefaultCredentials
./Invoke-SmokeTest.ps1 -BaseUri https://aplikacja.firma.pl -Mode delegate -ExpectedLogin 'FIRMA\marcin' -ExpectedAuth KERBEROS -UseDefaultCredentials
```

The script checks three samples with and without pooling, login, auth_scheme, row count, absence of INSERT permission and BusinessUser consistency. The DMV report setup/02-Inspect.sql requires diagnostic permissions. Record actual outcomes including errors. Stop the application, remove the environment secret and remove only your own lab objects after checking ownership. There is no automatic DROP.

Compilation and real tests are still pending. Expected results are not presented as measurements.

**Authentication answers “who are you?”. Authorization answers “what may you do?”. Diagnostics show what actually happened.**
