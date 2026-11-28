---
title: "Inside Kerberos #5 — Double Hop und eingeschränkte Delegierung"
date: 2027-01-02T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-double-hop"
description: "Inside Kerberos #5 — Double Hop und eingeschränkte Delegierung"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "Active Directory", "SQL Server 2022"]
---

## Ein zweites Ticket, kein weitergegebenes Passwort

SSMS verbindet sich mit SQL A, das über einen Linked Server auf SQL B zugreift. Das erste Ticket ist für A bestimmt, nicht für B. Bei klassischer Kerberos Constrained Delegation (KCD) authentifiziert A seine Anfrage mit seinem eigenen TGT und legt dem KDC mittels S4U2Proxy das weiterleitbare Evidence Ticket des Benutzers vor. Das KDC prüft Ticket, Benutzerbeschränkungen und msDS-AllowedToDelegateTo auf A. Es erstellt ein neues Ticket mit der Identität des Benutzers und B als Ziel, geschützt mit dem Dienstschlüssel von B, und liefert A den zugehörigen Sitzungsschlüssel. B authentifiziert und autorisiert unabhängig.

![Double-Hop-Ablauf](/images/inside-kerberos/05-double-hop.svg)

| Modell | Vertrauenskonfiguration |
|---|---|
| Uneingeschränkte Delegierung | Quellkonto; weitergegebenes TGT und breites Risiko |
| Klassische KCD | Quellkonto; erlaubte Ziel-SPNs |
| Ressourcenbasierte KCD (RBCD) | Zielkonto; zugelassene Prinzipale |

RBCD verwendet msDS-AllowedToActOnBehalfOfOtherIdentity. Protocol Transition nutzt S4U2Self und S4U2Proxy, ist aber bei einem geeigneten Kerberos-Ticket des ersten Hops nicht erforderlich. Current security context beim Linked Server versucht die Identität zu erhalten; explizite Remote-Anmeldedaten sind ein anderes Sicherheitsmodell.

## Labor

Verwende die dedizierten A/B-Instanzen, Gruppenzugriff und Probe-Tabelle aus Folge 4. Installiere einen unterstützten MSOLEDBSQL-Treiber mit vertrauenswürdigem TLS. Konfiguriere auf A KERBEROS_LAB_B für SQLB.firma.pl,1313 mit aktuellem Sicherheitskontext für den dedizierten Benutzer. Teste vor der AD-Änderung von einer Remote-Arbeitsstation aus. Ein Fehler ist eine Beobachtung, kein Beweis für fehlende Delegierung. Prüfe SPN-Besitzer und bestehende Richtlinien. Verwende das verlinkte Runbook und das abgesicherte KCD-Skript für Apply und Rollback; überschreibe niemals bestehende Delegierungslisten.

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

Nach Einrichtung von KCD für den Ziel-SPN die Replikation abwarten und Laborkontexte erneuern. Erwartet werden FIRMA\KerberosLabUser, KERBEROS und Zeile 1 auf B. Entferne beim Rollback nur den hinzugefügten Wert; bestehende Tickets und Verbindungen können Konfigurationsänderungen überdauern. Ein SSIS Agent Proxy unter einem eigenen Domänenkonto benötigt nicht zwangsläufig Delegierung. Siehe [MS-SFU](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-sfu/).



[Nächste Folge](/de/posts/2027-01-09-inside-kerberos-troubleshooting/)

[Vollständige Laboranleitung und Skripte](https://github.com/marcinpytlik/SQLManiak/tree/docs/inside-kerberos-series/labs/InsideKerberos). Nur erwartete Ergebnisse; Laborausführung steht aus.
