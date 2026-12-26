---
title: "Inside Kerberos #8 — Impersonation, Protocol Transition and delegation"
date: 2027-01-23T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-impersonation-and-delegation"
description: "Inside Kerberos #8 — Impersonation, Protocol Transition and delegation"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "KCD", "RBCD", "Active Directory", "SQL Server 2022"]
---

## 1. Three security boundaries

We continue the example: FIRMA\marcin uses https://aplikacja.firma.pl, application A runs as FIRMA\aplikacja, and SQLB.firma.pl:1313 runs as FIRMA\gMSA_SQL02$. Authenticating a request, executing code as the user, and accessing a remote service are distinct operations. In ASP.NET Core on Windows, having a ClaimsPrincipal does not imply a Windows token is available. The process has a primary token; a thread may have an impersonation token.

| Windows token level | Meaning |
|---|---|
| Anonymous | Server cannot identify the client |
| Identification | Server can identify the client and security information |
| Impersonation | Server can act as the client locally |
| Delegation | Server can represent the client remotely, subject to credentials and policy |

The token level is a diagnostic clue, not a guarantee of successful SQL connectivity. The final evidence is the identity and protocol of an actual session.

![Impersonation and delegation](/images/inside-kerberos/08-token-boundary-en.svg)

## 2. Impersonation in an application

ASP.NET Core normally executes code under the process identity. With Windows Authentication, obtain the request WindowsIdentity and explicitly open the connection under that identity. This excerpt requires Windows, an authenticated request, Microsoft.Data.SqlClient and a suitable host configuration. It does not construct a token from a textual username.

```csharp
if (HttpContext.User.Identity is not WindowsIdentity identity ||
    !identity.IsAuthenticated)
    throw new InvalidOperationException("Windows identity required.");

await WindowsIdentity.RunImpersonatedAsync(identity.AccessToken, async () =>
{
    using var current = WindowsIdentity.GetCurrent();
    // Log identity and impersonation level only, never token data.
    logger.LogInformation("Identity={Identity}; Level={Level}",
        current.Name, current.ImpersonationLevel);
    await using var connection = new SqlConnection(cs);
    await connection.OpenAsync();
    // Execute and dispose within the impersonated context.
});
```

cs uses Integrated Security=True, Encrypt=True and TrustServerCertificate=False. Connection pooling accounts for Windows identity; Pooling=False can be used in a controlled test. Do not execute operations outside the impersonation scope. Claims from a form or OIDC are not automatically Windows tokens.

## 3. Classic KCD: Kerberos on the first hop

The workstation obtains a ticket for HTTP/aplikacja.firma.pl and presents it to A. Service A does not need the user's password or TGT. With Service for User to Proxy (S4U2Proxy), A presents its own TGS credentials and the user's evidence ticket to A, requesting the target SQL SPN. The KDC checks the forwardable flag, permitted services and user account restrictions, among other conditions. If successful, it issues a ticket to B on behalf of the user and a session key to A. B verifies the ticket with its service key; SQL authorizes the user.

Classic “Use Kerberos only” configuration corresponds to msDS-AllowedToDelegateTo on the actual service A account, without enabling TrustedToAuthForDelegation. In IIS the actual HTTP SPN owner depends on kernel-mode authentication and useAppPoolCredentials.

## 4. Protocol Transition: the first hop is not Kerberos

If an application has authenticated a user using another mechanism (for example a certificate), it may obtain a Kerberos ticket on their behalf given appropriate trust and implementation. It must first reliably map the authenticated identity to an AD account. Never trust a username from an arbitrary HTTP parameter.

Service for User to Self (S4U2Self): A requests a ticket to its own service on behalf of the user using its own TGT. This ticket contains the user identity, but is neither their TGT nor proof that the user performed Kerberos authentication to A. S4U2Self alone does not provide SQL access.

S4U2Proxy: A uses the resulting evidence ticket to request a ticket to B. Classic Protocol Transition requires the appropriate TrustedToAuthForDelegation flag (“Use any authentication protocol”) and target SPN list. S4U2Self can exist without that flag, but obtaining a forwardable ticket and subsequent delegation depend on policy. User restrictions still apply.

![S4U2Self and S4U2Proxy](/images/inside-kerberos/08-s4u-flow-en.svg)

This is not a recipe for automatically converting arbitrary OIDC sign-in into Kerberos. The host must support an appropriate mechanism for obtaining a Windows context. A service trusted for Protocol Transition is a particularly sensitive trust boundary: the KDC relies on it to establish the user's identity.

## 5. RBCD: trust configured on the resource

Resource-Based Constrained Delegation (RBCD) moves policy to the target service B account. msDS-AllowedToActOnBehalfOfOtherIdentity is a security descriptor; the PowerShell property PrincipalsAllowedToDelegateToAccount helps inspect it. A does not need a classic permitted-SPN list for this path. With RBCD, S4U2Proxy may under specified conditions accept a non-forwardable S4U2Self ticket for a user not restricted from delegation; this does not bypass account protection.

![Classic KCD and RBCD](/images/inside-kerberos/08-delegation-trust-en.svg)

| Model | Where policy lives | Scope |
|---|---|---|
| Classic KCD | Account A | Target service SPN list |
| Classic KCD + Protocol Transition | Account A | SPN list and protocol transition permission |
| RBCD | Account B | Trusted source service identities |

RBCD limits trust to the resource account, not to an individual SPN on that account; dedicated service identities and control of AD object write permissions matter. Do not treat RBCD as an automatic replacement for KCD in every product.

**SQL Server support boundary:** Linked Servers documentation specifies constrained delegation pass-through support starting with SQL Server 2017 CU17, but excludes RBCD. Web application → SQL is a separate path; verify support for the host, driver and configuration. Do not use a linked server as an RBCD validation test.

## 6. Diagnostics without AD changes

These read-only commands require the ActiveDirectory module and appropriate rights. Assume an ordinary application account and SQL gMSA. For another account type, use Get-ADUser, Get-ADServiceAccount or Get-ADComputer as appropriate.

```powershell
setspn -Q HTTP/aplikacja.firma.pl
setspn -Q MSSQLSvc/SQLB.firma.pl:1313
Get-ADUser aplikacja -Properties ServicePrincipalName,msDS-AllowedToDelegateTo,TrustedForDelegation,TrustedToAuthForDelegation |
    Select-Object Name,ServicePrincipalName,msDS-AllowedToDelegateTo,TrustedForDelegation,TrustedToAuthForDelegation
Get-ADServiceAccount gMSA_SQL02 -Properties PrincipalsAllowedToDelegateToAccount |
    Select-Object Name,PrincipalsAllowedToDelegateToAccount
Get-ADUser marcin -Properties AccountNotDelegated |
    Select-Object Name,AccountNotDelegated
Get-ADAccountAuthorizationGroup -Identity marcin |
    Select-Object Name,SID
```

Check membership in Protected Users (the domain group's SID ends in RID 525) and AccountNotDelegated. Do not weaken these protections to repair an application. Client klist shows tickets in its logon session, not automatically those of service A. DC event 4769 may help when auditing is enabled; correlate time, account and service. Absence of a new event does not rule out a cached ticket.

## 7. Lab matrix and expected outcomes

In an isolated domain use separate accounts, trusted TLS and minimum SQL permissions. First validate the application's own connection, then impersonation and classic KCD. Treat Protocol Transition and RBCD as separate tests with a supporting host. Do not alter production policy or enable unconstrained delegation.

```sql
SELECT ORIGINAL_LOGIN() AS OriginalLogin,
       SUSER_SNAME() AS SecurityContext,
       CONNECTIONPROPERTY('auth_scheme') AS AuthScheme,
       CONNECTIONPROPERTY('net_transport') AS Transport,
       CONNECTIONPROPERTY('local_tcp_port') AS LocalPort;
```

| Test | Expected outcome |
|---|---|
| Application account without impersonation | FIRMA\aplikacja, KERBEROS with correct SPN |
| Impersonation without effective delegation | Remote access may be rejected |
| Classic KCD, valid first hop | FIRMA\marcin, KERBEROS |
| Protocol Transition, supported host | FIRMA\marcin, KERBEROS |
| RBCD, supported host and valid policy | FIRMA\marcin, KERBEROS |
| User protected from delegation | Expected delegation unavailable |

Record actual outcomes, not expected outcomes as measurements. Do not assume every error is ANONYMOUS LOGON. SQL login, CONNECT SQL and object permissions still apply. These tests have not been executed in a real AD/SQL environment during article preparation.

## 8. Conclusions

Impersonation determines whose context executes the code. Delegation determines whether a service may authenticate remotely on the user's behalf. Protocol Transition allows a supporting service to move from another authentication method to Kerberos, but does not relieve it of responsibility for identity.

**S4U2Self gives a ticket to yourself. S4U2Proxy gives a ticket to another service. Neither grants SELECT.**

Next: NTLM, Microsoft Entra ID and access tokens in episode 9.

## References

- [MS-SFU: S4U2Self](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-sfu/02636893-7a1f-4357-af9a-b672e3e3de13)
- [MS-SFU: S4U2Proxy](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-sfu/bde93b0e-f3c9-4ddf-9f44-e1453be7af5a)
- [MS-SFU: S4U2Proxy request and RBCD](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-sfu/ddb2cafd-1f01-4834-b52a-d4a5b34cd960)
- [ASP.NET Core Windows Authentication](https://learn.microsoft.com/en-us/aspnet/core/security/authentication/windowsauth?view=aspnetcore-10.0)
- [SQL Server Linked Servers](https://learn.microsoft.com/en-us/sql/relational-databases/linked-servers/linked-servers-database-engine?view=sql-server-ver16)

[Lab materials](https://github.com/marcinpytlik/SQLManiak/tree/master/labs/InsideKerberos).
