---
title: "Inside Kerberos #1 — Domänenanmeldung: Was passiert nach der Passworteingabe?"
date: 2026-12-05T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-domain-logon"
description: "Inside Kerberos #1 — Domänenanmeldung: Was passiert nach der Passworteingabe?"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "Active Directory", "SQL Server 2022"]
---

## Vom Anmeldebildschirm zum TGT

Auf einer Windows-Domänenarbeitsstation erfasst der Credential Provider die Anmeldedaten; die Local Security Authority (LSA) richtet die Anmeldesitzung ein. DC Locator findet über DNS und Domänenerkennung einen Domänencontroller (DC). Das Key Distribution Center (KDC) kann zunächst KDC_ERR_PREAUTH_REQUIRED mit Verschlüsselungsparametern und Salt zurückgeben. Bei klassischer passwortbasierter Kerberos-Anmeldung leitet der Client den langfristigen Benutzerschlüssel ab und schützt einen Zeitstempel (PA-ENC-TIMESTAMP). Der DC besitzt den entsprechenden Schlüssel bereits seit der Passwortvergabe. Er prüft Integrität, Zeit und Kontobeschränkungen; das Passwort selbst wird in diesem Kerberos-Austausch nicht übertragen.

![Ablauf der Domänenanmeldung](/images/inside-kerberos/01-logon.svg)

AS-REP enthält ein Ticket Granting Ticket (TGT), dessen verschlüsselter Teil durch den krbtgt-Schlüssel geschützt ist, sowie einen separat geschützten Antwortteil mit dem Client–TGS-Sitzungsschlüssel. Der Client kann den Sitzungsschlüssel gewinnen, nicht aber das Ticket entschlüsseln. Windows erstellt sein lokales Sicherheitstoken und prüft lokale Anmelderechte. Authentifizierung ist keine Autorisierung.

## Labor

Als gewöhnlicher Domänenbenutzer ausführen:

```powershell
whoami /user
whoami /groups
nltest /dsgetdc:firma.pl
Resolve-DnsName -Type SRV _kerberos._tcp.firma.pl
klist tgt
klist
w32tm /query /status
```

Auf dem DC zeigen bei aktiviertem Audit die Ereignisse 4768 und 4771 TGT-Anfragen und fehlgeschlagene Pre-Authentication. Offline-Anmeldung mit zwischengespeicherten Daten, Windows Hello, Smartcards und FAST unterscheiden sich von diesem vereinfachten Passwortszenario. Ein fehlendes Ereignis beweist nicht, dass kein TGT vorhanden ist.

[Nächste Folge](/de/posts/2026-12-12-inside-kerberos-tgt-and-cryptography/)

[Vollständige Laboranleitung und Skripte](https://github.com/marcinpytlik/SQLManiak/tree/docs/inside-kerberos-series/labs/InsideKerberos). Nur erwartete Ergebnisse; Laborausführung steht aus.

[RFC 4120](https://www.rfc-editor.org/rfc/rfc4120) · [RFC 3962](https://www.rfc-editor.org/rfc/rfc3962)
