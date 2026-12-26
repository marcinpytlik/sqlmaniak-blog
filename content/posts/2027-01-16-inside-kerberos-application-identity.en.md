---
title: "Inside Kerberos #7 — Three identities, one application: whom does SQL Server actually authenticate?"
date: 2027-01-16T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-application-identity"
description: "Inside Kerberos #7 — Three identities, one application: whom does SQL Server actually authenticate?"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "SQL Server 2022", "Authentication", "Connection Pooling"]
---

## 1. Three layers, three possible identities

The user FIRMA\marcin signs in on a workstation and opens https://aplikacja.firma.pl. The application on server A runs under FIRMA\aplikacja. SQL Server 2022 on SQLB.firma.pl listens on TCP 1313. This example assumes domain-joined Windows, ASP.NET Core, Microsoft.Data.SqlClient, working DNS, trusted TLS and Kerberos on the first connection. It is an isolated lab, not a production configuration.

![Three identity models](/images/inside-kerberos/07-application-identity-en.svg)

Authenticating the application user, the process identity and the SQL connection identity are distinct. Windows Authentication identifies the user to the application, but does not automatically change the execution context. The service account may have its own Ticket Granting Ticket (TGT); the user has a separate TGT in their logon session.

## 2. First connection: client to application

The client requests a ticket for the Service Principal Name (SPN) HTTP/aplikacja.firma.pl from the Key Distribution Center (KDC), unless a suitable ticket is cached. The KDC issues a ticket for the appropriate service account; the client presents it through Negotiate. Windows validates the ticket and the application receives the user identity. In Internet Information Services (IIS), the account accepting the ticket depends on kernel-mode authentication and useAppPoolCredentials. Do not assign the SPN to the process account without checking this configuration.

In ASP.NET Core, HttpContext.User.Identity.Name describes the request identity; WindowsIdentity.GetCurrent().Name describes the current Windows execution identity. They may differ.

## 3. Scenario A — application account

```text
Server=tcp:SQLB.firma.pl,1313;Database=KerberosLab;
Integrated Security=True;Encrypt=True;TrustServerCertificate=False;
```

Trusted_Connection=True is a synonym for Integrated Security=True in SqlClient. When opening a new physical connection the driver uses the current Windows security context. Without impersonation this is the application account. If a suitable ticket is not cached, the application account requests MSSQLSvc/SQLB.firma.pl:1313 using its own TGT. SQL Server accepts the ticket and checks the application account's rights. Kerberos Constrained Delegation (KCD) is unnecessary when the user's identity is not forwarded.

```sql
-- Dedicated lab only; grant minimum required database permissions.
CREATE LOGIN [FIRMA\aplikacja] FROM WINDOWS;
```

The end user does not need a SQL login. The application enforces business authorization. Expected ORIGINAL_LOGIN(): FIRMA\aplikacja; auth_scheme: KERBEROS (or NTLM if negotiation and policy permit it).

## 4. Scenario B — impersonation and KCD

The application opens the connection under the user context, for example through WindowsIdentity.RunImpersonatedAsync in ASP.NET Core on Windows. It needs an appropriate Windows token, not merely a username or ClaimsPrincipal. The token and delegation policy must permit access to the remote service. In classic KCD with a Kerberos first connection, the service obtains a new ticket to SQL on behalf of the user through S4U2Proxy using its own TGT and an evidence ticket. SQL checks the user's or groups' permissions.

```csharp
// Inside an authenticated request; cs contains Integrated Security=True.
if (HttpContext.User.Identity is not WindowsIdentity identity ||
    !identity.IsAuthenticated)
    throw new InvalidOperationException("Windows identity required.");

await WindowsIdentity.RunImpersonatedAsync(identity.AccessToken, async () =>
{
    await using var connection = new SqlConnection(cs);
    await connection.OpenAsync();
    // Execute and dispose of the connection in the same context.
});
```

This is illustrative code, not a complete application. Configure classic KCD on the actual service principal accepting the first ticket (for example FIRMA\aplikacja), with the target SPN MSSQLSvc/SQLB.firma.pl:1313. Do not enable unconstrained delegation. KCD alone does not activate impersonation. Missing delegation may cause ANONYMOUS LOGON or another error; it is not the only possible cause. Expected ORIGINAL_LOGIN(): FIRMA\marcin; auth_scheme: KERBEROS.

## 5. Scenario C — SQL Server Authentication

```text
Server=tcp:SQLB.firma.pl,1313;Database=KerberosLab;
Integrated Security=False;User ID=AppSqlLogin;Password=<secret>;
Encrypt=True;TrustServerCertificate=False;
```

The first connection to the application may still use Kerberos. The second uses a SQL login and password, not a TGT. With TDS 7.x (Tabular Data Stream) and TLS the typical sequence is TCP, PreLogin, TLS negotiation, LOGIN7 and the login response. SQL Server verifies the password against a stored hash and checks account status and permissions. In SQL Server 2022 a conventional instance login requires Mixed Mode. Do not confuse this with a contained database user.

If Integrated Security=True remains in the connection string, SqlClient ignores User ID and Password for conventional SQL login. Never store the password in source code or a repository; retrieve it from a controlled secret store. Expected ORIGINAL_LOGIN(): AppSqlLogin; auth_scheme: SQL. SPN and KCD are not required for this SQL connection.

## 6. Other Windows identities

A desktop application started by the user and connecting directly to SQL has only one network connection to SQL; delegation is unnecessary. If the process on A runs as a group Managed Service Account (gMSA), Active Directory manages its password and SQL sees, for example, FIRMA\gMSA_App$. Network Service, Local System or a virtual service account on domain-joined SERVERA normally accesses the network in its own context using the computer account FIRMA\SERVERA$. Local Service presents anonymous network credentials; do not confuse it with Network Service. Dedicated gMSAs reduce identity sharing between services. Local SQL connections may expose different identities for these accounts.

## 7. Connection pooling and auditing

SqlClient groups connections by factors including the exact connection string and, for integrated authentication, Windows identity. A shared application account or SQL login allows requests within the process to share pools when parameters match. Impersonation can create separate pools for users. Open need not mean a new physical connection or ticket. Close/Dispose normally returns the connection to the pool.

The application may pass its verified business identity through SESSION_CONTEXT (SQL Server 2016+). Set it with a parameterized command after each logical open and before business operations. Do not accept an arbitrary HTTP header as identity.

```csharp
await using var cmd = connection.CreateCommand();
cmd.CommandText = "EXEC sys.sp_set_session_context @key=N'BusinessUser', @value=@user;";
cmd.Parameters.Add("@user", SqlDbType.NVarChar, 256).Value = authenticatedUserName;
await cmd.ExecuteNonQueryAsync();
```

SESSION_CONTEXT is information supplied by the application, not Kerberos proof. A principal with access to the session can generally set its context; this is not a substitute for authorization or independent auditing. Do not log passwords, tokens or tickets. If using read_only, consider MARS restrictions and connection lifecycle; the example deliberately does not set it.

## 8. What does the DBA see?

```sql
SELECT ORIGINAL_LOGIN() AS OriginalLogin, SUSER_SNAME() AS SecurityContext,
       CONNECTIONPROPERTY('auth_scheme') AS AuthScheme,
       CONNECTIONPROPERTY('net_transport') AS Transport,
       CONNECTIONPROPERTY('local_tcp_port') AS LocalPort,
       SESSION_CONTEXT(N'BusinessUser') AS BusinessUser;
```

```sql
SELECT s.session_id,s.original_login_name,s.login_name,s.host_name,
       s.program_name,c.auth_scheme,c.client_net_address,c.local_tcp_port
FROM sys.dm_exec_sessions AS s
JOIN sys.dm_exec_connections AS c ON c.session_id=s.session_id
WHERE s.is_user_process=1;
```

The second report needs appropriate diagnostic permissions (for example VIEW SERVER PERFORMANCE STATE in SQL Server 2022). HOST_NAME and APP_NAME are client-supplied data, not identity proof. ORIGINAL_LOGIN shows the original login of the physical connection; SUSER_SNAME can change through EXECUTE AS.

| Model | Expected SQL login | auth_scheme | User delegation |
|---|---|---|---|
| Application account | FIRMA\aplikacja | KERBEROS | No |
| Impersonation + KCD | FIRMA\marcin | KERBEROS | Yes |
| SQL Authentication | AppSqlLogin | SQL | No |
| Direct desktop | FIRMA\marcin | KERBEROS | No |
| gMSA | FIRMA\gMSA_App$ | KERBEROS | No |
| Network Service/System | FIRMA\SERVERA$ | KERBEROS or NTLM | No |

Kerberos in a dynamic management view (DMV) does not prove delegation. Compare the original login and application context, and KDC event 4769 if needed. The table shows expected, not measured, results.

## 9. Lab and conclusions

In an isolated domain prepare an ordinary user, a separate application account, HTTP and SQL SPNs, a trusted certificate, the KerberosLab database and minimum permissions. Test the three primary variants using new physical connections (for example Pooling=False only in the test), then with pooling. The SQL variant requires a dedicated login and secure secret. Test missing KCD only in a dedicated lab; record the actual error, do not assume a particular message. Verify that write access is denied if the application should only read. Do not modify existing production accounts or policies.

Prefer gMSA and least privilege when the application enforces business authorization. Use delegation only when SQL really needs the user's identity. SQL Authentication is a separate model requiring secret management.

**Who you are in the application is not necessarily who you are in SQL Server.**

Next: impersonation, Protocol Transition and Resource-Based Constrained Delegation (RBCD) in episode 8.

## References

- [ASP.NET Core Windows Authentication](https://learn.microsoft.com/en-us/aspnet/core/security/authentication/windowsauth)
- [SqlClient connection string syntax](https://learn.microsoft.com/en-us/sql/connect/ado-net/connection-string-syntax)
- [SQL Server connection pooling](https://learn.microsoft.com/en-us/sql/connect/ado-net/sql-server-connection-pooling)
- [SESSION_CONTEXT](https://learn.microsoft.com/en-us/sql/t-sql/functions/session-context-transact-sql)
- [MS-SFU](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-sfu/)

[Lab materials and scripts](https://github.com/marcinpytlik/SQLManiak/tree/master/labs/InsideKerberos).
