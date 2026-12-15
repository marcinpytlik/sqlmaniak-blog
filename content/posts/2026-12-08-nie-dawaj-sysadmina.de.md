---
title: "Vergib nicht einfach sysadmin — Berechtigungen in SQL Server gezielt gestalten"
date: 2026-12-08T08:00:00+01:00
slug: sysadmin-nicht-einfach-vergeben
description: "Wie man SQL-Server-Berechtigungen nach dem Prinzip der geringsten Rechte begrenzt und warum sysadmin keine Standardlösung sein sollte."
tags: [SQLServer, Sicherheit, Berechtigungen, Sysadmin, DBA]
categories: [SQL Server]
draft: false
---

„Geben wir ihm einfach sysadmin, damit es funktioniert.“

Das ist einer der teuersten Sätze in der SQL-Server-Administration.

## Wer hat sysadmin?

```sql
SELECT
    sp.name,
    sp.type_desc
FROM sys.server_role_members AS srm
JOIN sys.server_principals AS sr
    ON sr.principal_id = srm.role_principal_id
JOIN sys.server_principals AS sp
    ON sp.principal_id = srm.member_principal_id
WHERE sr.name = N'sysadmin'
ORDER BY sp.name;
```

Jeder Eintrag in dieser Liste sollte begründet sein.

## Beginne mit dem tatsächlichen Bedarf

Frage nicht „Welche Rolle soll ich vergeben?“, sondern: „Welche Operation muss der Benutzer oder die Anwendung ausführen?“

## Berechtigungen für Prozeduren

```sql
GRANT EXECUTE ON OBJECT::dbo.usp_ProcessOrder
TO [AppUser];
```

## Lesezugriff auf eine einzelne Tabelle

```sql
GRANT SELECT ON OBJECT::dbo.Customers
TO [ReportingUser];
```

Man benötigt nicht immer `db_datareader` für die gesamte Datenbank.

## Eigene Rollen

```sql
CREATE ROLE [reporting_reader];
GO
GRANT SELECT ON SCHEMA::reporting TO [reporting_reader];
GO
ALTER ROLE [reporting_reader] ADD MEMBER [DOMAIN\User];
```

## Fazit

`sysadmin` sollte keine Abkürzung zur Lösung von Berechtigungsproblemen sein.

Ein besonnener DBA vergibt genau die notwendigen Rechte — und kann erklären, warum.