---
title: "Inside Kerberos #3 — From Connect in SSMS to a SQL Server service ticket"
date: 2026-12-19T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-sql-server-authentication"
description: "Inside Kerberos #3 — From Connect in SSMS to a SQL Server service ticket"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "Active Directory", "SQL Server 2022"]
---

## A service principal is not a network route

Connect using Windows Authentication to tcp:SQLA.firma.pl,1313. DNS resolves the address; the Service Principal Name (SPN) identifies the service, typically MSSQLSvc/SQLA.firma.pl:1313. SSPI (Security Support Provider Interface) can reuse a cached ticket. Otherwise the client sends TGS-REQ with its TGT, authenticator and SPN. The KDC encrypts the ticket for the AD account owning the SPN and returns a protected session key. Windows on SQL A can decrypt the ticket using the service account key and verify the AP-REQ authenticator. An authorized host retrieves managed gMSA credentials; the user password is not required.

![Service ticket sequence](/images/inside-kerberos/03-service-ticket.svg)

A duplicate or incorrectly owned SPN can cause a failed exchange; missing SPNs may lead to NTLM or a connection error. A successful ticket request is not proof of successful SQL authentication.

## FCI and Always On availability groups

For a failover cluster instance (FCI), use the virtual instance name. For an availability group (AG), use the listener name and TCP port. Microsoft recommends the same SQL service account across replicas for Kerberos through the listener. This additional example uses `FIRMA\gMSA_SQLAG$`, separate from the two-account A/B lab.

![AG listener](/images/inside-kerberos/03-ag-listener.svg)

```powershell
setspn -Q MSSQLSvc/AGLISTENER.firma.pl:1313
# Only after verifying ownership and absence of conflicts:
setspn -S MSSQLSvc/AGLISTENER.firma.pl:1313 'FIRMA\gMSA_SQLAG$'
```

Register the listener SPN on the SQL service account, not the listener computer object. Client listener SPNs are distinct from replica endpoint SPNs.

## MultiSubnetFailover

With RegisterAllProvidersIP=1, DNS can return multiple listener IPs including inactive ones. A supported driver with MultiSubnetFailover=True attempts TCP connections in parallel; without it behavior depends on the driver, including transparent network IP resolution (TNIR). With RegisterAllProvidersIP=0, DNS publishes the active IP and update/cache timing matters (HostRecordTTL). The option does not change DNS records, grant delegation, force Kerberos or change the expected SPN.

![TCP attempts and unchanged SPN](/images/inside-kerberos/03-multisubnet.svg)

```text
Server=tcp:AGLISTENER.firma.pl,1313;Database=KerberosLab;Integrated Security=True;Encrypt=True;TrustServerCertificate=False;MultiSubnetFailover=True;
```

Failover requires a new connection; a valid SPN does not recover an interrupted transaction. Supported drivers also benefit from this setting with single-subnet listeners and FCI.

## Lab

```powershell
setspn -Q MSSQLSvc/SQLA.firma.pl:1313
klist get MSSQLSvc/SQLA.firma.pl:1313
Test-NetConnection SQLA.firma.pl -Port 1313
```
```sql
SELECT ORIGINAL_LOGIN(), auth_scheme, net_transport, local_tcp_port
FROM sys.dm_exec_connections WHERE session_id=@@SPID;
```

Expect KERBEROS, TCP and port 1313 in a fresh remote session. DMV access may require permissions. TCP port 88 is used by Kerberos; TCP 135 is not a required step of a standard SQL TCP connection. TLS protects TDS separately. See [Microsoft SPN guidance](https://learn.microsoft.com/en-us/sql/database-engine/configure-windows/register-a-service-principal-name-for-kerberos-connections) and [AG listener connectivity](https://learn.microsoft.com/en-us/sql/database-engine/availability-groups/windows/listeners-client-connectivity-application-failover).

[Next episode](/en/posts/2026-12-26-inside-kerberos-sql-server-authorization/)

[Full lab guide and scripts](https://github.com/marcinpytlik/SQLManiak/tree/docs/inside-kerberos-series/labs/InsideKerberos). Expected results only; lab execution pending.

[RFC 4120](https://www.rfc-editor.org/rfc/rfc4120) · [RFC 3962](https://www.rfc-editor.org/rfc/rfc3962)
