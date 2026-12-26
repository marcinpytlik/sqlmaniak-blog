---
title: "Inside Kerberos #9 — Beyond Kerberos: NTLM, Entra ID and tokens"
date: 2027-01-30T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-beyond-kerberos"
description: "Inside Kerberos #9 — Beyond Kerberos: NTLM, Entra ID and tokens"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "NTLM", "Microsoft Entra ID", "SQL Server 2022", "SqlClient"]
---

## 1. Four authentication models

We continue with FIRMA.PL, user FIRMA\marcin and SQLB.firma.pl:1313. Kerberos and NTLM are Windows authentication mechanisms; SQL Authentication validates a login and password in the engine; Microsoft Entra ID uses an access token. They are not four variants of Kerberos. Our baseline is SQL Server 2022 and Microsoft.Data.SqlClient; Azure SQL examples are explicitly identified. Authentication does not grant data permissions.

![Four models](/images/inside-kerberos/09-auth-models-en.svg)

## 2. NTLMv2 — challenge-response

NTLM (NT LAN Manager) does not use a TGT or SPN to issue a ticket. In simplified terms, the client sends NEGOTIATE_MESSAGE, the server replies with CHALLENGE_MESSAGE containing a random challenge, and the client returns AUTHENTICATE_MESSAGE with a cryptographic response computed from password-derived material, the challenge and additional NTLMv2 data. The password is not sent in plaintext. For domain accounts, the server normally validates the response via Netlogon with a domain controller; local accounts can use the local account database. AD can therefore still participate. Session keys protect messages according to negotiated options; NTLM does not replace TLS.

![NTLM challenge-response](/images/inside-kerberos/09-ntlm-en.svg)

NTLMv2 does not provide mutual authentication guarantees comparable to Kerberos. Relay risks and weak configurations call for limiting NTLM, auditing, channel protection and suitable policies. Do not enable NTLMv1 or weaken policies for this test.

## 3. Negotiate and the double hop

Windows Security Support Provider Interface (SSPI) offers Negotiate, which can select Kerberos or NTLM. Kerberos is preferred when the appropriate ticket can be obtained. Incorrect SPNs, IP addresses or missing trust may result in NTLM or an error, depending on client and policy. Not every Kerberos failure falls back. Test over TCP with an FQDN from another computer; do not infer remote behavior from a local connection.

NTLM cannot forward user credentials to a second server in the classic double hop. An application can connect as its own account; that is not delegation. Supported Protocol Transition (episode 8) may change a non-Kerberos first hop into a Kerberos second hop, requiring separate implementation and trust. Trusted_Connection=True alone does not solve this.

```powershell
Resolve-DnsName SQLB.firma.pl
Test-NetConnection SQLB.firma.pl -Port 1313
setspn -Q MSSQLSvc/SQLB.firma.pl:1313
klist
```

These commands do not change configuration; klist shows the current logon session's cache, not all service sessions.

## 4. Active Directory and Microsoft Entra ID

AD DS provides Kerberos, NTLM, LDAP, domain computer accounts and Windows policies, among other services. Microsoft Entra ID is an identity service using technologies including OAuth 2.0 and OpenID Connect. Synchronizing identities does not make them a single protocol. An ID token for application sign-in is not a SQL access token. An access token must target the correct resource. SQL Windows Authentication and SqlClient Active Directory Integrated are not synonyms: the latter obtains an Entra token in a supported environment.

## 5. Access tokens and trust boundaries

An application obtains a token from Entra ID using an appropriate OAuth flow. An access token is often a signed JWT, but clients should treat it as an opaque secret. It is neither a password nor a TGS ticket. The resource validates signature, issuer, audience, lifetime and required identity information; SQL then maps the identity to a principal and checks permissions. Decoding a JWT is not signature validation. Never log tokens or submit them to online decoders. Use TLS with certificate validation.

![Token flow](/images/inside-kerberos/09-entra-token-en.svg)

A delegated token can represent a user; an application can also obtain a token for its own identity. A token for the application API is not automatically a SQL token. In supported OAuth On-Behalf-Of scenarios, a token exchange for the correct resource and appropriate permissions are required; this is not KCD.

## 6. Service Principal and Managed Identity

A service principal represents an application in a particular Entra tenant. Application (client) ID, tenant ID and object ID are distinct identifiers. Credentials may be a secret, certificate or federated identity depending on the flow. Active Directory Service Principal connection-string mode uses client ID and secret; certificates require an appropriate external token acquisition method.

Managed Identity is an Azure-managed identity for a supported resource hosting the application. A system-assigned identity follows the resource lifecycle; a user-assigned identity is a separate resource. The application obtains tokens without managing a password itself. This does not grant SQL rights automatically or make managed identity available on every on-premises server. The client identity and the identity SQL Server itself uses to communicate with Entra have separate roles.

## 7. SQL Server 2022 versus Azure SQL

SQL Server 2022 introduces Entra authentication on Windows and Linux in supported configurations. Azure Arc provides an app registration setup path; documentation also describes Windows SQL Server configuration without Arc. Azure VMs have their own setup path. Installing SQL Server 2022, joining a domain or synchronizing accounts is not sufficient. Prerequisites include tenant configuration, an Entra administrator, trusted TLS and appropriate connectivity/directory services. Arc documentation limits the server-side managed identity setup for Entra authentication to SQL Server 2025 on Windows; distinguish that from a client managed identity acquiring tokens. Verify current requirements for the specific platform before deployment.

For Azure SQL Database, an administrator can create an Entra user in the appropriate database (example requires a configured administrator and an unambiguous identity):

```sql
CREATE USER [AppIdentity] FROM EXTERNAL PROVIDER;
GRANT SELECT ON OBJECT::dbo.Probe TO [AppIdentity];
```

SQL Server 2022 has its own rules for external logins and users; follow the documentation for that version rather than automatically copying Azure SQL scripts to an on-premises instance. Do not grant db_owner for a read test.

## 8. SqlClient — connection strings and tokens

The following two examples target Azure SQL Database and require prior authorization of the identity. The first selects a system-assigned managed identity on a supported host. For a user-assigned identity, add User ID with the client ID in modern SqlClient. The second uses a service principal; obtain its secret from a secure store rather than the repository.

```text
Server=tcp:example.database.windows.net,1433;Database=KerberosLab;
Authentication=Active Directory Managed Identity;
Encrypt=True;TrustServerCertificate=False;
```

```text
Server=tcp:example.database.windows.net,1433;Database=KerberosLab;
Authentication=Active Directory Service Principal;
User ID=<client-id>;Password=<secret>;
Encrypt=True;TrustServerCertificate=False;
```

Starting with Microsoft.Data.SqlClient 7.0, driver-provided Entra modes require the matching Microsoft.Data.SqlClient.Extensions.Azure package. In 6.1 the mechanisms are included in the driver. This next example uses an explicit token with Azure.Identity and SqlClient (Azure SQL Database, system-assigned managed identity). Do not combine AccessToken with Authentication, Integrated Security, User ID or Password. Never log the token.

```csharp
using Azure.Core;
using Azure.Identity;
using Microsoft.Data.SqlClient;

var credential = new ManagedIdentityCredential();
var token = await credential.GetTokenAsync(
    new TokenRequestContext(new[] { "https://database.windows.net/.default" }));
await using var connection = new SqlConnection(
    "Server=tcp:example.database.windows.net,1433;Database=KerberosLab;" +
    "Encrypt=True;TrustServerCertificate=False;Pooling=False;");
connection.AccessToken = token.Token;
await connection.OpenAsync();
```

This is illustrative code; Pooling=False is only for an isolated test. In production prefer driver authentication or a stable AccessTokenCallback (available since 5.2). The raw AccessToken and callback are both pool-key components; changing tokens or creating new callbacks may fragment pools. A callback must return tokens for the same identity for a given pool key. Manage token lifetime; do not assume every Open creates a physical connection.

## 9. DBA diagnostics

Run this query in the actual client session. auth_scheme is a measured result: typical values are KERBEROS, NTLM and SQL; FEDAUTH is encountered for federated authentication, depending on platform. Never record the expected value as a test result.

```sql
SELECT ORIGINAL_LOGIN() AS OriginalLogin,
       SUSER_SNAME() AS SecurityContext,
       CONNECTIONPROPERTY('auth_scheme') AS AuthScheme,
       CONNECTIONPROPERTY('net_transport') AS Transport;
```

```sql
SELECT s.session_id, s.original_login_name, s.program_name,
       c.auth_scheme, c.encrypt_option, c.client_net_address
FROM sys.dm_exec_sessions AS s
JOIN sys.dm_exec_connections AS c ON c.session_id = s.session_id
WHERE s.is_user_process = 1;
```

The second report requires appropriate diagnostic rights, such as VIEW SERVER PERFORMANCE STATE in SQL Server 2022. Azure SQL has different visibility rules. For Kerberos inspect SPNs, cache and DC event 4769; for NTLM inspect relevant sign-in and credential-validation events (such as 4776) when auditing is enabled; for Entra inspect sign-in logs for the relevant principal type and tenant, resource and SQL permissions. Never log secrets. HOST_NAME and APP_NAME are client-supplied data, not proof of identity.

## 10. Matrix and lab

| Model | Client credential | SQL identity | KCD |
|---|---|---|---|
| Kerberos | Service Ticket | Windows account | Only with suitable delegation |
| NTLMv2 | Challenge-response | Windows account | Not in NTLM itself |
| SQL Authentication | Login and password | SQL login | No |
| Entra — user | Access token | Entra user principal | No |
| Entra — Service Principal / Managed Identity | Access token | Application principal | No |

In an isolated lab validate Kerberos, SQL Authentication and, if policy permits, an existing NTLMv2 connection. Do not force NTLM by changing production SPNs. Test Entra on a previously configured platform, separately for users and application identities. Verify permitted SELECT and denied writes. Record server and driver versions, identity, auth_scheme, TLS and operation result. These are expected scenarios, not measurements already performed.

**Changing the authentication protocol does not change least privilege. A token, ticket or password is not SELECT permission.**

Episode 10 combines these observations in an ASP.NET Core lab.

## References

- <https://learn.microsoft.com/en-us/windows-server/security/kerberos/ntlm-overview>
- <https://learn.microsoft.com/en-us/windows/win32/secauthn/microsoft-negotiate>
- <https://learn.microsoft.com/en-us/sql/relational-databases/security/authentication-access/azure-ad-authentication-sql-server-overview?view=sql-server-ver16>
- <https://learn.microsoft.com/en-us/sql/connect/ado-net/sql/azure-active-directory-authentication>
- <https://learn.microsoft.com/en-us/sql/sql-server/azure-arc/managed-identity>
- <https://learn.microsoft.com/en-us/sql/connect/ado-net/sql-server-connection-pooling>
- <https://learn.microsoft.com/en-us/dotnet/api/microsoft.data.sqlclient.sqlconnection.accesstokencallback>

[Lab materials](https://github.com/marcinpytlik/SQLManiak/tree/master/labs/InsideKerberos).
