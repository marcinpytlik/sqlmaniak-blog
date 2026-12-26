---
title: "Inside Kerberos #4 — Kerberos kennt deine Identität; SQL Server entscheidet über deine Rechte"
date: 2026-12-26T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-sql-server-authorization"
description: "Inside Kerberos #4 — Kerberos kennt deine Identität; SQL Server entscheidet über deine Rechte"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "Active Directory", "SQL Server 2022"]
---

## Ein Ticket ist kein Login

Das KDC prüft sys.server_principals nicht. Nachdem Windows das Ticket akzeptiert hat, stellt es den Sicherheitskontext mit Benutzer-SID und Gruppeninformationen bereit, die unter anderem aus dem Privilege Attribute Certificate (PAC) stammen. SQL Server erstellt sein Anmeldetoken und prüft Instanz-, Datenbank- und Objektberechtigungen.

![Authentifizierung und Autorisierung](/images/inside-kerberos/04-authorization.svg)

Ein gewöhnlicher Benutzer kann sich über eine AD-Gruppe anmelden, auch ohne individuelles SQL-Login. ORIGINAL_LOGIN() identifiziert weiterhin den Benutzer. DENY kann über andere Gruppen erworbene Rechte einschränken, vorbehaltlich Ausnahmen wie sysadmin. Fehler 18456 allein erklärt die Ursache nicht: Prüfe State und Beschreibung im SQL Server Error Log.

## Labor

Erstelle in einer isolierten Domäne die Gruppe FIRMA\KerberosLabReaders, füge KerberosLabUser hinzu und erneuere dessen Anmeldesitzung. Erstelle als Administrator auf SQL A die dedizierten Objekte nur, wenn sie noch nicht existieren.

```sql
CREATE LOGIN [FIRMA\KerberosLabReaders] FROM WINDOWS;
GO
CREATE DATABASE KerberosLab;
GO
USE KerberosLab;
CREATE USER [FIRMA\KerberosLabReaders] FOR LOGIN [FIRMA\KerberosLabReaders];
CREATE TABLE dbo.Probe(Id int PRIMARY KEY);
INSERT dbo.Probe VALUES (1);
GRANT SELECT ON dbo.Probe TO [FIRMA\KerberosLabReaders];
GO
```

Verbinde dich als gewöhnlicher Benutzer und führe Folgendes aus. SELECT sollte erfolgreich sein, INSERT ohne weitere Berechtigungen abgelehnt werden. Ein gewöhnliches Konto ohne passendes Login oder Gruppe kann ein Ticket erhalten und dennoch an der SQL-Anmeldung scheitern. Gruppenänderungen aktualisieren nicht sofort alle aktiven Sitzungen. **KCD gewährt kein SELECT.** Kerberos Constrained Delegation (KCD), Thema der nächsten Folge, erlaubt einem Dienst, den Benutzer gegenüber ausgewählten Diensten zu vertreten, nicht deren Daten zu lesen.

```sql
SELECT ORIGINAL_LOGIN(), SUSER_SNAME(), USER_NAME();
SELECT name,type,usage,sid FROM sys.login_token;
SELECT name,type,usage,sid FROM sys.user_token;
SELECT HAS_PERMS_BY_NAME(NULL,NULL,'CONNECT SQL');
SELECT * FROM dbo.Probe;
```

[Nächste Folge](/de/posts/2027-01-02-inside-kerberos-double-hop/)

[Vollständige Laboranleitung und Skripte](https://github.com/marcinpytlik/SQLManiak/tree/docs/inside-kerberos-series/labs/InsideKerberos). Nur erwartete Ergebnisse; Laborausführung steht aus.
