---
title: "Inside Kerberos #2 — TGT, passwords and Kerberos cryptography"
date: 2026-12-12T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-tgt-and-cryptography"
description: "Inside Kerberos #2 — TGT, passwords and Kerberos cryptography"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "Active Directory", "SQL Server 2022"]
---

## Where does AD get the user's key?

Active Directory derives long-term account keys when the password is set or changed. For classic AES Kerberos, RFC 3962 defines PBKDF2-HMAC-SHA1 followed by key derivation; the default iteration count is 4096. Salt and parameters must match, and account history can affect salt. NT hashes and AES keys are not interchangeable. Protected supplemental credentials in AD contain Kerberos key material; this lab does not retrieve secrets.

![Two copies of the session key](/images/inside-kerberos/02-keys.svg)

| Key | Purpose |
|---|---|
| User long-term key | Pre-authentication and protected AS-REP |
| krbtgt key | Encrypted part of TGT |
| Client–TGS session key | TGS request authenticator and reply protection (or a subkey) |
| SQL service key | Encrypted part of service ticket |
| Client–SQL session key | AP-REQ authenticator and mutual authentication |

The KDC creates session key S1 and places it inside the encrypted TGT and in a separately protected response. The client can recover S1 and prove possession, but cannot modify the TGT. A ticket alone is insufficient without its corresponding session key.

## Lab

```powershell
klist tgt
klist
Get-ADUser KerberosLabUser -Properties pwdLastSet,msDS-KeyVersionNumber,msDS-SupportedEncryptionTypes |
    Select-Object Name,pwdLastSet,msDS-KeyVersionNumber,msDS-SupportedEncryptionTypes
```

Observe the encryption type, flags, expiry and key version number (KVNO). Typical TGT defaults are 10 hours and seven days renewable, subject to domain policy. A password change does not instantly revoke all tickets. Do not export keys or tickets. Kerberos session keys are not TLS session keys.

[Next episode](/en/posts/2026-12-19-inside-kerberos-sql-server-authentication/)

[Full lab guide and scripts](https://github.com/marcinpytlik/SQLManiak/tree/docs/inside-kerberos-series/labs/InsideKerberos). Expected results only; lab execution pending.

[RFC 4120](https://www.rfc-editor.org/rfc/rfc4120) · [RFC 3962](https://www.rfc-editor.org/rfc/rfc3962)
