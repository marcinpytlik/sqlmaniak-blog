---
title: "Inside Kerberos #5 — Double Hop and constrained delegation"
date: 2027-01-02T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-double-hop"
description: "Inside Kerberos #5 — Double Hop and constrained delegation"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "Active Directory", "SQL Server 2022"]
---

## A second ticket, not a forwarded password

SSMS connects to SQL A, which accesses SQL B through a linked server. The first ticket is for A, not B. In classic Kerberos Constrained Delegation (KCD), A authenticates its request with its own TGT and presents the user's forwardable evidence ticket to the KDC via S4U2Proxy. The KDC checks the evidence ticket, user restrictions and msDS-AllowedToDelegateTo on A. It issues a new ticket with the user's identity and B as the target, protected with B's service key, and provides A with the corresponding session key. B authenticates and authorizes independently.

![Double Hop sequence](/images/inside-kerberos/05-double-hop.svg)

| Model | Trust configuration |
|---|---|
| Unconstrained delegation | Source account; forwarded TGT and broad risk |
| Classic KCD | Source account; permitted target SPNs |
| Resource-based KCD (RBCD) | Target account; principals allowed to act on its behalf |

RBCD uses msDS-AllowedToActOnBehalfOfOtherIdentity. Protocol transition uses S4U2Self and S4U2Proxy, but is unnecessary when the first hop supplies a suitable Kerberos ticket. Current security context on a linked server attempts to preserve identity; explicit remote credentials represent a different security model.

## Lab

Use the dedicated A/B instances, group access and probe table from episode 4. Install a supported MSOLEDBSQL provider with trusted TLS. On A configure KERBEROS_LAB_B pointing to SQLB.firma.pl,1313 with current security context for the dedicated user. Before changing AD, test from a remote workstation. A failure is an observation, not proof of missing delegation. Inspect SPN ownership and existing policy. Use the linked runbook and guarded KCD script for Apply and Rollback; never overwrite existing delegation lists.

```sql
SELECT ORIGINAL_LOGIN(), CONNECTIONPROPERTY('auth_scheme');
SELECT * FROM OPENQUERY([KERBEROS_LAB_B],
 'SELECT ORIGINAL_LOGIN() AS LoginName,
 CONVERT(nvarchar(40),CONNECTIONPROPERTY(''auth_scheme'')) AS AuthScheme,
 Id FROM KerberosLab.dbo.Probe');
```
```powershell
Get-ADServiceAccount gMSA_SQL01 -Properties msDS-AllowedToDelegateTo,TrustedForDelegation,TrustedToAuthForDelegation
Get-ADUser KerberosLabUser -Properties AccountNotDelegated
setspn -Q MSSQLSvc/SQLB.firma.pl:1313
```

After applying KCD to the target SPN, allow replication and refresh lab contexts. Expect FIRMA\KerberosLabUser, KERBEROS and row 1 on B. Roll back only the added value; existing tickets and connections can survive configuration changes. SSIS Agent Proxy running under its own domain account does not inherently require delegation. See [MS-SFU](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-sfu/).



[Next episode](/en/posts/2027-01-09-inside-kerberos-troubleshooting/)

[Full lab guide and scripts](https://github.com/marcinpytlik/SQLManiak/tree/docs/inside-kerberos-series/labs/InsideKerberos). Expected results only; lab execution pending.
