---
title: "Können wir uns einen REBUILD leisten? Indexwartung in einer SQL-Server-Datenbank mit mehreren Terabyte"
date: 2026-12-27T21:07:00+01:00
draft: true
translationKey: "sql-server-index-rebuild-capacity"
slug: "sql-server-index-rebuild-kapazitaetsrisiko"
description: "Eine DBA-Fallstudie: Kapazität der Dateigruppe, MAXSIZE, Transaktionsprotokoll und Bedarf einer Indexneuerstellung vor der Wartung bewerten."
categories: ["SQL Server"]
tags: ["SQL Server 2022", "DBA", "Indizes", "REBUILD", "Storage", "Leistung", "VLDB"]
---

## Können wir die Indizes neu erstellen?

In einer großen SQL-Server-Umgebung bin ich auf eine zunächst einfache Frage gestoßen: Können wir Indizes in einer Datenbank mit mehreren Terabyte neu erstellen?

Mehrere Datendateien gehören zu einer Dateigruppe. Einige haben kaum freien Platz, andere können noch wachsen. Der freie Platz auf dem Volume ist größer als das zulässige Wachstum der Datei. Die größten Indizes belegen mehrere Terabyte.

Ich beginne nicht mit ALTER INDEX, sondern mit einer Kapazitätsbilanz.

Das Beispiel ist von einer realen DBA-Analyse inspiriert. Namen, Aufbau und Zahlen wurden durch ein **fiktives Lehrmodell** ersetzt. Es werden weder Produktionsdaten noch Messwerte eines ausgeführten REBUILD veröffentlicht. Der Schwerpunkt liegt auf Rowstore in SQL Server 2019/2022 unter Windows.

## 1. Drei unterschiedliche Bedeutungen von freiem Speicherplatz

| Größe | Bedeutung |
|---|---|
| Freie Seiten innerhalb der Datendatei | Bereits der Datei zugewiesener Platz für neue Allokationen |
| Freier Platz auf dem Volume | Vom Betriebssystem angezeigter Platz, den alle Dateien auf diesem Volume gemeinsam nutzen |
| Zulässiges Dateiwachstum | Verbleibender Platz bis MAXSIZE unter Berücksichtigung von Autogrowth und Engine-Grenzen |

Diese Werte sind nicht austauschbar. SQL Server nutzt nicht automatisch den gesamten freien Platz eines Volumes, wenn eine Datei MAXSIZE erreicht hat oder FILEGROWTH deaktiviert ist. MAXSIZE=UNLIMITED hebt physische und Engine-Grenzen ebenfalls nicht auf.

Freie Seiten in einer anderen Dateigruppe stehen nicht automatisch für den REBUILD dieses Index zur Verfügung.

## 2. Fallstudie: 9000 GiB Datendateien

Im Modell befinden sich vier Dateien in PRIMARY. Alle Größen sind in GiB angegeben (1 GiB = 2³⁰ Byte). Die Zahlen wurden gegenüber dem tatsächlichen Fall bewusst verändert.

| Datei | Volume | Größe GiB | Intern frei GiB | Wachstum bis zum Limit GiB |
|---|---|---:|---:|---:|
| A1 | A | 3500 | 0 | 20 |
| A2 | A | 2500 | 100 | 30 |
| B1 | B | 2000 | 100 | 100 |
| B2 | B | 1000 | 200 | UNLIMITED |
| Gesamt | | 9000 | 400 | |

Auf Volume A sind 600 GiB und auf Volume B 500 GiB frei. Als Beispiel nehmen wir eine Betriebsreserve von 100 GiB pro Volume und aktiviertes Autogrowth für alle Dateien an.

| Volume | Physisch frei | Nach Abzug der Reserve | Theoretisches Wachstum der Dateigruppe |
|---|---:|---:|---:|
| A | 600 | 500 | min(500, 20 + 30) = 50 |
| B | 500 | 400 | 400 (physische Grenze) |
| Gesamt | 1100 | 900 | 450 |

Die ungefähre Allokationsobergrenze dieser Dateigruppe beträgt **400 + 450 = 850 GiB**. Dies ist kein reservierter Speicherplatz, sondern eine statische Obergrenze unter den getroffenen Annahmen. Zusätzliche interne Reserven, gleichzeitige Vorgänge, Autogrowth-Schrittgrößen, Storage-Grenzen und AUTOGROW_ALL_FILES sind nicht berücksichtigt. Liegen LOG oder tempdb auf demselben Volume wie Datendateien, konkurrieren sie um dieselbe Reserve. Die 600 GiB dürfen nicht separat für A1 und A2 gezählt werden.

## 3. Proportional Fill: Wohin gelangen neue Seiten?

SQL Server verteilt Allokationen innerhalb einer Dateigruppe proportional zum freien Platz der Dateien. Eine Datei mit großer Reserve kann einen höheren Anteil neuer Allokationen aufnehmen. Dies bedeutet weder gleichmäßige I/O-Verteilung noch automatische Verschiebung aller vorhandenen Daten.

Im Modell ist das Wachstum der ersten beiden Dateien begrenzt, während die letzte bis an Systemgrenzen wachsen kann. Ein großer REBUILD kann deshalb ein einzelnes Volume stark belasten. Vor einer Erhöhung von MAXSIZE oder dem Hinzufügen einer Datei prüfe ich Storage-Vorgaben, tatsächlichen Durchsatz, Latenzen und Kapazitätsplanung. UNLIMITED allein ist kein Plan.

## 4. Warum benötigt REBUILD Speicherplatz?

Beim REBUILD wird eine neue Struktur erstellt, während die alte bis zum Abschluss der entsprechenden Phase weiterhin Platz belegt. Große Freigaben können bis nach COMMIT aufgeschoben werden. Je nach Modus entstehen zusätzlich Kosten für Sortierarbeitsbereiche, einen temporären Mapping-Index bei bestimmten Online-Operationen und Zeilenversionierung. Online bedeutet weder kostenfrei noch sperrenfrei.

SORT_IN_TEMPDB=ON kann Zwischenergebnisse der Sortierung nach tempdb verlagern, nicht aber die Zielstruktur des Index. Ist keine Sortierung erforderlich, hat der Parameter möglicherweise keine Wirkung. Platz für die Transaktionsprotokolle von tempdb und Benutzerdatenbank muss ebenfalls eingeplant werden.

Die Größe des neuen Index hängt unter anderem von FILLFACTOR, Komprimierung, Datentypen und Datenverteilung einschließlich LOB ab. UsedGiB entspricht nicht exakt den zusätzlichen Allokationskosten. Es ist ein Hinweis für die Vorauswahl, keine Garantie.

Beispielindizes (fiktiv):

| Index | Aktueller UsedGiB | Vorläufige Entscheidung bei 850 GiB Obergrenze |
|---|---:|---|
| IX_A (clustered) | 4500 | Vollständigen REBUILD zurückstellen |
| IX_B (clustered) | 1500 | Vollständigen REBUILD zurückstellen |
| IX_C (nonclustered) | 700 | Zu wenig Reserve; verschieben und messen |
| IX_D (nonclustered) | 200 | Kandidat für weitere Prüfung, keine automatische Freigabe |

Bei dieser Vorauswahl nehme ich eine vergleichbare Größe der neu aufgebauten Struktur an. Die Anteile von IN_ROW_DATA, LOB_DATA und ROW_OVERFLOW_DATA sind noch nicht bekannt; die Tabelle liefert daher keine genaue Berechnung zusätzlicher GiB.

## 5. Diagnoseskript: zunächst Metadaten

Die folgenden Blöcke führe ich nach Auswahl der richtigen Datenbank nacheinander in einer separaten SSMS-Sitzung aus. Sie stehen auch in einer einzigen SQL-Datei zur Verfügung. Sie führen weder ALTER INDEX noch Dateiänderungen oder DML auf Benutzerobjekten aus. Nur lokale temporäre Tabellen werden erstellt. Geeignete Diagnoseberechtigungen sind erforderlich, unter anderem VIEW SERVER STATE unter 2019 oder VIEW SERVER PERFORMANCE STATE unter 2022 für sys.dm_os_volume_stats sowie unter 2022 VIEW DATABASE PERFORMANCE STATE und VIEW SECURITY DEFINITION für sys.dm_db_partition_stats. Bei eingeschränkten Berechtigungen ist die Vollständigkeit der Ergebnisse zu prüfen.

### 5.1. Dateien, Dateigruppen und Volumes

```sql
-- Run in a new SSMS session; replace the database name.
USE [YourDatabase];
GO
SET NOCOUNT ON;

IF OBJECT_ID('tempdb..#RebuildFiles') IS NOT NULL
    DROP TABLE #RebuildFiles;

SELECT df.file_id, fg.name AS FilegroupName,
       df.name AS LogicalFile,
       df.state_desc, fg.is_read_only, fg.is_autogrow_all_files,
       df.is_read_only AS FileReadOnly,
       CONVERT(bigint, df.size) AS SizePages,
       CONVERT(bigint, FILEPROPERTY(df.name, 'SpaceUsed')) AS UsedPages,
       df.max_size AS MaxSizePages,
       df.growth AS GrowthSetting,
       df.is_percent_growth,
       NULLIF(vs.volume_id, N'') AS VolumeId,
       vs.volume_mount_point,
       vs.available_bytes AS VolumeFreeBytes
INTO #RebuildFiles
FROM sys.database_files AS df
JOIN sys.filegroups AS fg ON fg.data_space_id = df.data_space_id
OUTER APPLY sys.dm_os_volume_stats(DB_ID(), df.file_id) AS vs
WHERE df.type = 0;

SELECT file_id, FilegroupName, LogicalFile, state_desc,
       is_read_only, FileReadOnly, is_autogrow_all_files,
       CAST(SizePages / 131072.0 AS decimal(19,2)) AS SizeGiB,
       CAST(UsedPages / 131072.0 AS decimal(19,2)) AS UsedGiB,
       CAST((SizePages-UsedPages) / 131072.0 AS decimal(19,2)) AS FreeGiB,
       MaxSizePages, GrowthSetting, is_percent_growth,
       VolumeId, volume_mount_point,
       CAST(VolumeFreeBytes / 1073741824.0 AS decimal(19,2)) AS VolumeFreeGiB
FROM #RebuildFiles
ORDER BY FilegroupName, file_id;
```

Dateigrößen werden in 8-KiB-Seiten angegeben. 131072 Seiten entsprechen 1 GiB. MaxSizePages=-1 bedeutet Wachstum bis zu Engine- und Storage-Grenzen, 0 bedeutet kein weiteres Wachstum. GrowthSetting=0 deaktiviert Autogrowth. Bei prozentualem Wachstum ist die Schrittgröße nicht konstant.

### 5.2. Wachstumsbudget einer Dateigruppe

```sql
-- Screening budget for ONE target filegroup, not the entire database.
DECLARE @TargetFilegroup sysname = N'PRIMARY';
DECLARE @ReserveGiB decimal(19,2) = 100.0;

IF NOT EXISTS (SELECT 1 FROM #RebuildFiles WHERE FilegroupName = @TargetFilegroup)
    THROW 51001, 'Target filegroup not found.', 1;

;WITH F AS
(
    SELECT VolumeId, volume_mount_point, VolumeFreeBytes,
           (SizePages - UsedPages) / 131072.0 AS InternalFreeGiB,
           CASE
             WHEN GrowthSetting = 0 OR MaxSizePages = 0 THEN 0
             WHEN MaxSizePages = -1 AND SizePages < 2147483647
                THEN (2147483647 - SizePages) / 131072.0
             WHEN MaxSizePages > SizePages
                THEN (CONVERT(bigint, MaxSizePages) - SizePages) / 131072.0
             ELSE 0
           END AS FileGrowthLimitGiB
    FROM #RebuildFiles
    WHERE FilegroupName = @TargetFilegroup
      AND state_desc = 'ONLINE' AND is_read_only = 0 AND FileReadOnly = 0
),
V AS
(
    SELECT VolumeId, MIN(volume_mount_point) AS ExampleMountPoint,
           CASE WHEN COUNT(InternalFreeGiB) = COUNT(*)
                THEN SUM(InternalFreeGiB) END AS InternalFreeGiB,
           SUM(FileGrowthLimitGiB) AS FileGrowthLimitGiB,
           CASE WHEN VolumeId IS NOT NULL
                     AND COUNT(VolumeFreeBytes) = COUNT(*)
                THEN MIN(VolumeFreeBytes) / 1073741824.0 END AS PhysicalFreeGiB
    FROM F
    GROUP BY VolumeId
)
SELECT VolumeId, ExampleMountPoint,
       CAST(InternalFreeGiB AS decimal(19,2)) AS InternalFreeGiB,
       CAST(FileGrowthLimitGiB AS decimal(19,2)) AS FileGrowthLimitGiB,
       CAST(PhysicalFreeGiB AS decimal(19,2)) AS PhysicalFreeGiB,
       CAST(CASE WHEN PhysicalFreeGiB IS NULL THEN NULL
                 WHEN PhysicalFreeGiB <= @ReserveGiB THEN 0
                 WHEN PhysicalFreeGiB - @ReserveGiB < FileGrowthLimitGiB
                   THEN PhysicalFreeGiB - @ReserveGiB
                 ELSE FileGrowthLimitGiB END AS decimal(19,2)) AS GrowthCeilingGiB
FROM V
ORDER BY ExampleMountPoint;
```

GrowthCeilingGiB ist der kleinere Wert aus dem gesamten Wachstumspotenzial der Dateigruppendateien auf diesem Volume und dem freien Volumenplatz nach Abzug der festgelegten Reserve. NULL bedeutet, dass keine belastbare Obergrenze berechnet werden kann. Die Gruppierung erfolgt nach Volume-Identität, nicht nach Laufwerkbuchstaben. Eine Zeile ohne Volume-ID erfordert eine zusätzliche Prüfung und wird nicht als ein bekanntes Laufwerk betrachtet. Die Summe kann das erreichbare Wachstum dennoch überschätzen, etwa durch Autogrowth-Schritte, gemeinsam genutzten Thin-Provisioning-Storage oder AUTOGROW_ALL_FILES. Die Reserve ist individuell festzulegen.

### 5.3. Größte Indizes und Allokationskomponenten

```sql
-- Largest enabled rowstore indexes and their allocation types/partitions.
IF OBJECT_ID('tempdb..#RebuildIndexParts') IS NOT NULL
    DROP TABLE #RebuildIndexParts;

SELECT s.name AS SchemaName, t.name AS TableName, i.name AS IndexName,
       i.object_id, i.index_id, i.type_desc, i.fill_factor,
       ps.partition_number, ps.row_count, ds.name AS IndexDataSpace,
       fg.name AS RowstoreFilegroup, lobds.name AS TableLobDataSpace,
       ps.in_row_used_page_count AS InRowPages,
       ps.lob_used_page_count AS LobPages,
       ps.row_overflow_used_page_count AS OverflowPages,
       ps.used_page_count AS UsedPages,
       ps.reserved_page_count AS ReservedPages
INTO #RebuildIndexParts
FROM sys.dm_db_partition_stats AS ps
JOIN sys.indexes AS i ON i.object_id = ps.object_id AND i.index_id = ps.index_id
JOIN sys.tables AS t ON t.object_id = i.object_id
JOIN sys.schemas AS s ON s.schema_id = t.schema_id
JOIN sys.data_spaces AS ds ON ds.data_space_id = i.data_space_id
LEFT JOIN sys.destination_data_spaces AS dds
  ON dds.partition_scheme_id = i.data_space_id
 AND dds.destination_id = ps.partition_number
LEFT JOIN sys.filegroups AS fg
  ON fg.data_space_id = COALESCE(dds.data_space_id, i.data_space_id)
LEFT JOIN sys.data_spaces AS lobds ON lobds.data_space_id = t.lob_data_space_id
WHERE i.type IN (1,2) AND i.is_disabled = 0
  AND i.is_hypothetical = 0 AND t.is_ms_shipped = 0;

SELECT TOP (30) SchemaName, TableName, IndexName, type_desc,
       COUNT(*) AS Partitions,
       CAST(SUM(InRowPages)/131072.0 AS decimal(19,2)) AS InRowGiB,
       CAST(SUM(LobPages)/131072.0 AS decimal(19,2)) AS LobGiB,
       CAST(SUM(OverflowPages)/131072.0 AS decimal(19,2)) AS OverflowGiB,
       CAST(SUM(UsedPages)/131072.0 AS decimal(19,2)) AS UsedGiB,
       CAST(SUM(ReservedPages)/131072.0 AS decimal(19,2)) AS ReservedGiB
FROM #RebuildIndexParts
GROUP BY SchemaName, TableName, IndexName, type_desc
ORDER BY SUM(UsedPages) DESC;

SELECT TOP (50) SchemaName, TableName, IndexName, partition_number,
       IndexDataSpace, RowstoreFilegroup, TableLobDataSpace, fill_factor,
       CAST(InRowPages/131072.0 AS decimal(19,2)) AS InRowGiB,
       CAST(LobPages/131072.0 AS decimal(19,2)) AS LobGiB,
       CAST(OverflowPages/131072.0 AS decimal(19,2)) AS OverflowGiB,
       CAST(UsedPages/131072.0 AS decimal(19,2)) AS UsedGiB,
       CAST(ReservedPages/131072.0 AS decimal(19,2)) AS ReservedGiB
FROM #RebuildIndexParts
ORDER BY UsedPages DESC;
```

DMV-Werte sind näherungsweise Metadatenzählungen. Used und Reserved unterscheiden sich; ich trenne IN_ROW, LOB und OVERFLOW. Die Aufteilung nach Partitionen ermöglicht die Prüfung, ob eine vorhandene einzelne Partition statt des ganzen Index neu erstellt werden kann. RowstoreFilegroup zeigt den Zielort des Index beziehungsweise der Partition; LOB kann separat platziert sein und muss zusätzlich geprüft werden. UsedGiB der Tabelle und ihres Clustered Index werden nicht als zwei separate Kopien der Daten gezählt.

## 6. LOG und tempdb benötigen eigene Budgets

Auch eine geringe aktuelle Protokollauslastung in SIMPLE bedeutet nicht, dass eine große Operation in das bereits zugewiesene LOG passt. Eine aktive Transaktion kann die Wiederverwendung des Protokollplatzes verhindern; ONLINE REBUILD verursacht zusätzlichen Aufwand bei gleichzeitiger DML. FULL und regelmäßige LOG-Backups garantieren keine Freigabe des aktiven Protokollbereichs. Das Wiederherstellungsmodell ändere ich nicht eigens für Wartung ohne genehmigten Recovery-Plan.

Ich prüfe Größe, Auslastung und Wachstumsgrenzen des Transaktionsprotokolls sowie den Grund für die unterbliebene Wiederverwendung. Auch pausierte RESUMABLE-Operationen werden geprüft:

```sql
-- Transaction log and resumable operations in the target database.
SELECT name, recovery_model_desc, log_reuse_wait_desc,
       is_accelerated_database_recovery_on
FROM sys.databases WHERE database_id = DB_ID();

SELECT CAST(total_log_size_in_bytes/1073741824.0 AS decimal(19,2)) AS LogSizeGiB,
       CAST(used_log_space_in_bytes/1073741824.0 AS decimal(19,2)) AS LogUsedGiB,
       used_log_space_in_percent
FROM sys.dm_db_log_space_usage;

SELECT total_vlf_count, active_vlf_count, log_truncation_holdup_reason
FROM sys.dm_db_log_stats(DB_ID());

SELECT f.name, f.size/131072.0 AS LogFileGiB,
       f.max_size AS MaxSizePages, f.growth, f.is_percent_growth,
       v.volume_id, v.volume_mount_point,
       v.available_bytes/1073741824.0 AS VolumeFreeGiB
FROM sys.database_files AS f
OUTER APPLY sys.dm_os_volume_stats(DB_ID(), f.file_id) AS v
WHERE f.type = 1;

SELECT OBJECT_SCHEMA_NAME(object_id) AS SchemaName,
       OBJECT_NAME(object_id) AS TableName, name AS IndexName,
       partition_number, state_desc, percent_complete, page_count
FROM sys.index_resumable_operations;
```

VolumeFreeGiB wird für Dateien auf demselben Volume nicht addiert. In tempdb prüfe ich separat Dateigröße und freien Datenplatz (sys.dm_db_file_space_usage), LOG (sys.dm_db_log_space_usage) und Reserven auf den Volumes. Ist ADR aktiv, prüfe ich auch die Kosten des Persistent Version Store in der Benutzerdatenbank. Bei AG oder Replikation berücksichtige ich Transport- und Redo-Warteschlangen sowie Replikationsverzögerungen.

## 7. Erst jetzt messe ich Fragmentierung und Seitendichte

Rechtfertigt hohe Fragmentierung die Kosten eines REBUILD? Nicht für sich allein. Ich benötige Belege dafür, dass der Indexzustand tatsächliche Abfragen beeinflusst. Aus Query Store vergleiche ich Dauer, CPU, logische Lesevorgänge, Pläne und Ausführungszahlen. Kleine, unbenutzte oder selten gescannte Indizes benötigen nicht unbedingt eine Reorganisation. Bei falschen Kardinalitätsschätzungen kann eine Statistikaktualisierung sinnvoller sein.

Die optionale physische Messung bleibt standardmäßig deaktiviert. Ich aktiviere sie nur für einen geprüften Index und eine bestimmte Partition:

```sql
-- Optional physical statistics: OFF by default.
DECLARE @RunPhysicalStats bit = 0;
DECLARE @TargetSchema sysname = N'dbo';
DECLARE @TargetTable sysname = NULL;
DECLARE @TargetIndex sysname = NULL;
DECLARE @PartitionNumber int = 1;
DECLARE @Mode varchar(8) = 'LIMITED';

IF @RunPhysicalStats = 1
BEGIN
    IF @Mode NOT IN ('LIMITED','SAMPLED')
        THROW 51002, 'Use LIMITED or SAMPLED only.', 1;
    DECLARE @ObjectId int = OBJECT_ID(QUOTENAME(@TargetSchema) + N'.'
                                      + QUOTENAME(@TargetTable), 'U');
    DECLARE @IndexId int = (SELECT index_id FROM sys.indexes
        WHERE object_id = @ObjectId AND name = @TargetIndex
          AND type IN (1,2) AND is_disabled = 0 AND is_hypothetical = 0);

    IF @ObjectId IS NULL OR @IndexId IS NULL OR NOT EXISTS
    (
        SELECT 1 FROM sys.partitions
        WHERE object_id = @ObjectId AND index_id = @IndexId
          AND partition_number = @PartitionNumber
    )
        THROW 51003, 'Specify an existing rowstore index and partition.', 1;

    SELECT partition_number, alloc_unit_type_desc, index_level, page_count,
           avg_fragmentation_in_percent, avg_page_space_used_in_percent
    FROM sys.dm_db_index_physical_stats
         (DB_ID(), @ObjectId, @IndexId, @PartitionNumber, @Mode)
    WHERE alloc_unit_type_desc = 'IN_ROW_DATA' AND index_level = 0;
END
ELSE
    PRINT 'Physical scan skipped. Enable only for one reviewed target.';

DROP TABLE #RebuildIndexParts;
DROP TABLE #RebuildFiles;
```

LIMITED kann selbst bei einem großen Einzelindex spürbare I/O verursachen und liefert keinen Wert für avg_page_space_used_in_percent. SAMPLED schätzt die Seitendichte, kann aber aufwendig sein (bei Strukturen unter 10.000 Seiten werden alle Seiten gescannt). Ich führe es nicht über eine ganze Multi-Terabyte-Datenbank aus. Bei AG kann sogar ein Lesevorgang auf dem Sekundärreplikat REDO beeinträchtigen. Die Messung erfolgt in einem festgelegten Fenster unter Beobachtung der Ressourcenauslastung.

## 8. REBUILD, REORGANIZE oder nichts?

| Beobachtung | Entscheidung |
|---|---|
| Kein messbares Leistungsproblem | Kein REBUILD nur wegen der Fragmentierung |
| Problem mit Planschätzung | Selektive Statistikaktualisierung erwägen |
| Nutzen verbesserter physischer Seitenorganisation und ausreichendes Budget | REBUILD eines bestimmten Index oder einer Partition erwägen |
| Schrittweise Wartung erforderlich und geringe Reserve | REORGANIZE prüfen: benötigt freien Platz in der Datei, kann erhebliches LOG erzeugen und aktualisiert keine Statistiken |
| Kurzes Wartungsfenster und unterstütztes Szenario | ONLINE=ON und RESUMABLE=ON erwägen; Pausieren erhält beide Strukturen und beseitigt die Platzkosten nicht |

Vor ONLINE und RESUMABLE prüfe ich Edition sowie Einschränkungen des konkreten Index. RESUMABLE ist nicht mit SORT_IN_TEMPDB=ON kombinierbar. MAXDOP und FILLFACTOR werden nicht automatisch nach einer magischen Zahl gesetzt; zunächst prüfe ich Arbeitslast und Schreibmuster.

## 9. Checkliste vor der Wartung

- [ ] Qualifikation anhand von Abfragen und Messungen, nicht allein anhand der Fragmentierung.
- [ ] Dateigruppe, Partitionen, LOB und aktuelle Allokationen identifizieren.
- [ ] Kapazitätsbudget mit Reserve pro tatsächlichem Volume.
- [ ] LOG, tempdb, ADR, AG/Replikation und aktive Operationen prüfen.
- [ ] Backup, Recovery-Pfad und Wartungsfenster verifizieren.
- [ ] Pilot mit einem repräsentativen kleineren Index und Ressourcenmessung.
- [ ] Abbruchgrenzen definieren: Speicherreserve, LOG, I/O, Sperren, Zeit und HA-Verzögerung.
- [ ] Effekt nach Abschluss messen und Wartungsrichtlinie anpassen.

Bei den riesigen Strukturen unseres Beispiels starte ich keine pauschale Neuerstellung. Ich gehe von konkreten Kandidaten aus, nach Prüfung im Labor und Freigabe der Produktionsbedingungen.

## Fazit

Fragmentierung ist nur ein Signal. Bei einer Multi-Terabyte-Datenbank können die tatsächliche Nutzung des Index, Seitendichte, Kapazitätsbudget und Auswirkungen auf die gesamte Instanz wichtiger sein als ein einfacher Prozentgrenzwert. Ein gut gestalteter Wartungsprozess beantwortet zwei Fragen: Ist die Maßnahme notwendig, und können wir sie sicher ausführen?

**Der beste REBUILD ist nicht der, den wir gestartet haben. Es ist der, dessen Kosten sich durch ein messbares Ergebnis rechtfertigen lassen.**

## Microsoft-Dokumentation

- [Optimize index maintenance](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/reorganize-and-rebuild-indexes?view=sql-server-ver16)
- [Disk space requirements for index DDL](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/disk-space-requirements-for-index-ddl-operations)
- [Transaction log disk space for index operations](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/transaction-log-disk-space-for-index-operations)
- [Online index operation guidelines](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/guidelines-for-online-index-operations)
- [Database files and filegroups](https://learn.microsoft.com/en-us/sql/relational-databases/databases/database-files-and-filegroups)
- [sys.database_files](https://learn.microsoft.com/en-us/sql/relational-databases/system-catalog-views/sys-database-files-transact-sql)
- [sys.dm_os_volume_stats](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-os-volume-stats-transact-sql)
- [sys.dm_db_partition_stats](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-partition-stats-transact-sql)
- [sys.dm_db_index_physical_stats](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-index-physical-stats-transact-sql)
- [sys.dm_db_log_space_usage](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-db-log-space-usage-transact-sql?view=sql-server-ver16)
