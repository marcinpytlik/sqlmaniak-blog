---
title: "Inside Kerberos #2 — TGT, Passwörter und Kerberos-Kryptografie"
date: 2026-12-12T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-tgt-and-cryptography"
description: "Inside Kerberos #2 — TGT, Passwörter und Kerberos-Kryptografie"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "Active Directory", "SQL Server 2022"]
---

## Woher kennt AD den Benutzerschlüssel?

Active Directory leitet langfristige Kontoschlüssel bei der Passwortvergabe oder -änderung ab. Für klassisches AES-Kerberos definiert RFC 3962 PBKDF2-HMAC-SHA1 mit anschließender Schlüsselableitung; standardmäßig 4096 Iterationen. Salt und Parameter müssen übereinstimmen, und die Kontohistorie kann das Salt beeinflussen. NT-Hash und AES-Schlüssel sind nicht austauschbar. Geschützte zusätzliche Anmeldedaten in AD enthalten Kerberos-Schlüsselmaterial; in diesem Labor werden keine Geheimnisse ausgelesen.

![Zwei Exemplare des Sitzungsschlüssels](/images/inside-kerberos/02-keys.svg)

| Schlüssel | Zweck |
|---|---|
| Langfristiger Benutzerschlüssel | Pre-Authentication und geschütztes AS-REP |
| krbtgt-Schlüssel | Verschlüsselter Teil des TGT |
| Client–TGS-Sitzungsschlüssel | Authenticator der TGS-Anfrage und Schutz der Antwort (oder Subkey) |
| SQL-Dienstschlüssel | Verschlüsselter Teil des Diensttickets |
| Client–SQL-Sitzungsschlüssel | AP-REQ-Authenticator und gegenseitige Authentifizierung |

Das KDC erzeugt S1 und legt den Schlüssel sowohl im verschlüsselten TGT als auch in einem separat geschützten Antwortteil ab. Der Client kann S1 gewinnen und dessen Besitz nachweisen, aber das TGT nicht verändern. Ein Ticket allein reicht ohne zugehörigen Sitzungsschlüssel nicht aus.

## Labor

```powershell
klist tgt
klist
Get-ADUser KerberosLabUser -Properties pwdLastSet,msDS-KeyVersionNumber,msDS-SupportedEncryptionTypes |
    Select-Object Name,pwdLastSet,msDS-KeyVersionNumber,msDS-SupportedEncryptionTypes
```

Beobachte Verschlüsselungstyp, Flags, Ablauf und Schlüsselversionsnummer (KVNO). Typische TGT-Standardwerte sind zehn Stunden und sieben Tage erneuerbare Gültigkeit, abhängig von der Domänenrichtlinie. Eine Passwortänderung widerruft nicht sofort alle Tickets. Keine Schlüssel oder Tickets exportieren. Kerberos-Sitzungsschlüssel sind keine TLS-Sitzungsschlüssel.

[Nächste Folge](/de/posts/2026-12-19-inside-kerberos-sql-server-authentication/)

[Vollständige Laboranleitung und Skripte](https://github.com/marcinpytlik/SQLManiak/tree/docs/inside-kerberos-series/labs/InsideKerberos). Nur erwartete Ergebnisse; Laborausführung steht aus.

[RFC 4120](https://www.rfc-editor.org/rfc/rfc4120) · [RFC 3962](https://www.rfc-editor.org/rfc/rfc3962)
