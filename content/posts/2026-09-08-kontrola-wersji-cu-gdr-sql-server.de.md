---
title: "Wie lassen sich SQL-Server-Versionen, CUs und GDRs über mehrere Instanzen hinweg kontrollieren?"
date: 2026-09-08
slug: sql-server-versionen-cu-gdr-kontrollieren
description: "Ein praxisorientierter Ansatz zur Inventarisierung von SQL-Server-Builds, zur Unterscheidung von CUs und GDRs und zur Planung von Updates für mehrere Instanzen."
tags: [SQLServer, CU, GDR, Patching, DBA, Security]
categories: [SQL Server]
draft: false
---

Das Patchen einer einzelnen SQL-Server-Instanz ist eine technische Aufgabe.

Das Patchen von Dutzenden Instanzen wird zu einem Managementprozess.

## Version einer Instanz ermitteln

```sql
SELECT
    @@SERVERNAME AS ServerName,
    SERVERPROPERTY('ProductVersion') AS ProductVersion,
    SERVERPROPERTY('ProductLevel') AS ProductLevel,
    SERVERPROPERTY('Edition') AS Edition,
    SERVERPROPERTY('ProductUpdateLevel') AS ProductUpdateLevel,
    SERVERPROPERTY('ProductUpdateReference') AS ProductUpdateReference;
```

Entscheidend ist die vollständige Buildnummer. Die Angabe „SQL Server 2022“ allein reicht nicht aus.

## CU und GDR

Ein CU (Cumulative Update) enthält eine kumulative Sammlung von Fehlerkorrekturen. Ein GDR (General Distribution Release) umfasst vor allem Sicherheitsupdates und kritische Korrekturen für einen bestimmten Wartungszweig.

Die wichtigste Regel:

> Vergleiche die vollständige Buildnummer mit der freigegebenen Baseline deiner Organisation.

## Baseline-Tabelle

```sql
CREATE SCHEMA patch;
GO

CREATE TABLE patch.SqlBuildBaseline
(
    SqlBuildBaselineId int IDENTITY(1,1) NOT NULL,
    MajorVersion int NOT NULL,
    ProductVersion varchar(50) NOT NULL,
    UpdateType varchar(20) NOT NULL,
    UpdateName varchar(100) NULL,
    ReleaseDate date NULL,
    IsApproved bit NOT NULL,
    IsCurrentTarget bit NOT NULL,
    Notes nvarchar(1000) NULL,
    CONSTRAINT PK_SqlBuildBaseline
        PRIMARY KEY CLUSTERED (SqlBuildBaselineId),
    CONSTRAINT UQ_SqlBuildBaseline_ProductVersion
        UNIQUE (ProductVersion)
);
GO
```

## Patch-Historie

Dokumentiere:

- den Build vor dem Update,
- den Build nach dem Update,
- Beginn und Ende,
- den Status,
- die Change-Nummer,
- das Validierungsergebnis,
- Informationen über einen Neustart.

## Validierung nach dem Patchen

Prüfe:

- die Version der Datenbank-Engine,
- den Status der Dienste,
- das SQL Server Error Log,
- den Zustand der Datenbanken,
- Always On oder FCI,
- SQL Server Agent,
- kritische Jobs,
- Database Mail,
- Backups,
- Monitoring.

```sql
SELECT
    name,
    state_desc,
    user_access_desc,
    recovery_model_desc
FROM sys.databases
ORDER BY name;
```

## Gesamtablauf

1. Inventarisierung.
2. Ziel-Build auswählen.
3. Anforderungen analysieren.
4. Im Labor testen.
5. Rückfallplan erstellen.
6. Wartungsfenster festlegen.
7. Update installieren.
8. Neustart durchführen.
9. Validieren.
10. Dokumentation aktualisieren.

## Zusammenfassung

Die Kontrolle von CUs und GDRs erfordert ein zentrales Register, eine Baseline, eine Historie und eine Validierung.

Ein besonnener DBA patcht nicht aus dem Gedächtnis.

Er aktualisiert die SQL-Server-Landschaft auf Grundlage von Daten, Standards und einem dokumentierten Prozess.
