---
title: "0 MB frei in einer MDF- oder NDF-Datei – wo fehlt tatsächlich Speicherplatz?"
date: 2026-12-27T21:25:00+01:00
draft: true
translationKey: "sql-server-zero-free-mdf-filegroup"
slug: "sql-server-0-mb-frei-dateigruppe"
description: "Die Warnung über 0 MB freien Speicherplatz in SQL Server diagnostizieren, Partitionen und Allokationseinheiten Dateigruppen zuordnen, Fehler 1101/1105 einordnen und Autogrowth kontrollieren."
categories: ["SQL Server"]
tags: ["SQL Server 2022", "DBA", "MDF", "NDF", "Filegroup", "Autogrowth", "Partitionierung"]
---

## Das Laufwerk hat freien Platz, aber die Datendatei meldet 0 MB

Bei einer DBA-Analyse begegnete mir eine Warnung über null freien Speicherplatz innerhalb einer Datendatei. Die erste Frage war: Hat SQL Server gerade keinen Platz mehr zum Schreiben?

Das Betriebssystem meldete tatsächlich noch viel freien physischen Speicherplatz. Die Datenbank hatte mehrere Dateigruppen, von denen einige nahezu vollständig belegt waren. Die Autogrowth-Einstellungen sahen sehr kleine Wachstumsschritte vor.

Bereits zuvor habe ich beschrieben, [warum eine Datei trotz aktiviertem Autogrowth nicht wachsen kann](/de/posts/autogrowth-wlaczony-plik-bazy-nie-rozszerza-sql-server/). Hier interessiert mich eine andere Frage: **Welche Dateigruppe erhält die nächste Allokation, und könnte sie trotz freien Platzes auf dem Laufwerk fehlschlagen?**

Die Beispiele beziehen sich auf SQL Server 2019/2022 unter Windows. Zahlen, Namen und Größen sind ein fiktives Lehrmodell, das von einer realen Analyse inspiriert ist; die Produktionskonfiguration wird nicht offengelegt.

## 1. Datei, Dateigruppe und Volume nicht verwechseln

MDF und NDF sind Datendateien; LDF enthält das Transaktionsprotokoll. Die physische Dateigröße sagt nicht, wie viele Seiten bereits allokiert wurden. Freier Platz innerhalb einer Datei ist nicht dasselbe wie freier Platz auf dem Volume. Außerdem stehen freie Seiten einer anderen Dateigruppe einem Index oder einer Partition mit Allokationen in einer bestimmten Gruppe nicht automatisch zur Verfügung.

Beispiel mit drei Dateigruppen auf demselben Volume:

| Dateigruppe / Datei | Größe GiB | Intern frei GiB | Autogrowth |
|---|---:|---:|---|
| PRIMARY / LabPrimary | 120 | 20 | 1 MiB |
| FG_HOT / LabHot | 200 | 0 | 64 MiB |
| FG_ARCHIVE / LabArchive | 160 | 0,1 | 100 MiB |

Auf dem Volume sind 700 GiB frei, und LabHot hat MAXSIZE 240 GiB. Alle Dateigruppen sind im Beispiel beschreibbar.

Wenn aktuelle INSERTs in FG_HOT gelangen, lösen die 20 GiB freien Platzes in PRIMARY das Problem nicht. LabHot kann noch wachsen, allerdings verbleiben nur 40 GiB bis zur konfigurierten Grenze, und weitere Allokationen können von erfolgreichem Autogrowth abhängen. Der Messwert 0 MiB allein beweist noch keinen Schreibfehler.

## 2. Schritt eins: den genauen Dateizustand prüfen

Zunächst identifiziere ich die in der Warnung genannte Datenbank und Datei. FILEPROPERTY(name,'SpaceUsed') wird im Kontext der richtigen Datenbank nur für gewöhnliche ROWS-Datendateien gelesen. Die Diagnoseabfragen sind rein lesend und erfordern ausreichende Metadatensichtbarkeit. sys.dm_os_volume_stats benötigt unter SQL Server 2019 VIEW SERVER STATE, unter SQL Server 2022 VIEW SERVER PERFORMANCE STATE.

```sql
-- Run in the affected user database, not in master.
USE [YourDatabase];
GO

SELECT DB_NAME() AS DatabaseName,
       df.file_id, df.name AS LogicalFile,
       fg.name AS FilegroupName, df.state_desc,
       df.size AS SizePages, u.UsedPages,
       CONVERT(bigint, df.size) - u.UsedPages AS FreePages,
       CAST(df.size / 128.0 AS decimal(19,3)) AS SizeMiB,
       CAST((CONVERT(bigint, df.size) - u.UsedPages) / 128.0
            AS decimal(19,3)) AS FreeMiB,
       df.max_size AS MaxSizePages,
       CASE
         WHEN df.max_size = -1 THEN 'UNLIMITED'
         WHEN df.max_size = 0 THEN 'NO_GROWTH'
         ELSE CONVERT(varchar(40),
                      CAST(df.max_size / 128.0 AS decimal(19,2))) + ' MiB'
       END AS ConfiguredMax,
       CASE
         WHEN df.growth = 0 THEN 'DISABLED'
         WHEN df.is_percent_growth = 1 THEN CONCAT(df.growth, '%')
         ELSE CONCAT(CAST(df.growth / 128.0 AS decimal(19,2)), ' MiB')
       END AS GrowthSetting,
       vs.volume_id, vs.volume_mount_point,
       CAST(vs.available_bytes / 1073741824.0 AS decimal(19,2)) AS VolumeFreeGiB
FROM sys.database_files AS df
JOIN sys.filegroups AS fg ON fg.data_space_id = df.data_space_id
CROSS APPLY (VALUES (CONVERT(bigint, FILEPROPERTY(df.name, 'SpaceUsed'))))
    AS u(UsedPages)
OUTER APPLY sys.dm_os_volume_stats(DB_ID(), df.file_id) AS vs
WHERE df.type = 0
ORDER BY fg.name, df.file_id;
```

Eine Seite ist 8 KiB groß; 128 Seiten entsprechen 1 MiB. FreePages unterscheidet echtes Null von einer durch Rundung erzeugten Null im Monitoring-Dashboard. NULL bedeutet nicht null, sondern dass die Messung nicht interpretiert werden kann. Freie Seiten unterscheiden sich außerdem von ungenutzten Bytes innerhalb bereits allokierter Seiten.

VolumeFreeGiB beschreibt das ganze Volume, nicht eine exklusive Reserve für die einzelne Datei. Haben mehrere Dateien dieselbe volume_id, addiere ich diesen Wert nicht mehrfach. MAXSIZE=-1 bedeutet nicht unbegrenztes Wachstum: Engine und Storage setzen Grenzen.

## 3. Schritt zwei: Welche Dateigruppe hat tatsächlich ein Problem?

Das Ergebnis einer einzelnen Datei reicht zur Bewertung der gesamten Gruppe nicht aus.

```sql
-- ROWS filegroup summary; unknown measurements remain NULL.
;WITH F AS
(
    SELECT df.data_space_id, df.state, df.is_read_only,
           df.size AS SizePages,
           CONVERT(bigint, FILEPROPERTY(df.name, 'SpaceUsed')) AS UsedPages
    FROM sys.database_files AS df
    WHERE df.type = 0
)
SELECT fg.name AS FilegroupName, fg.is_default,
       fg.is_read_only, fg.is_autogrow_all_files,
       COUNT(*) AS DataFileCount,
       SUM(CASE WHEN F.state = 0 AND F.is_read_only = 0 THEN 1 ELSE 0 END)
           AS OnlineWritableFiles,
       CAST(SUM(CONVERT(bigint, F.SizePages))/128.0 AS decimal(19,3)) AS SizeMiB,
       CASE WHEN COUNT(F.UsedPages) = COUNT(*)
            THEN CAST(SUM(CONVERT(bigint,F.SizePages)-F.UsedPages)/128.0
                 AS decimal(19,3)) END AS FreeMiB,
       SUM(CASE WHEN F.state = 0 AND F.is_read_only = 0
                AND F.UsedPages IS NULL THEN 1 ELSE 0 END) AS UnknownWritableFiles,
       CASE WHEN SUM(CASE WHEN F.state = 0 AND F.is_read_only = 0
                               AND F.UsedPages IS NULL THEN 1 ELSE 0 END) = 0
                  AND fg.is_read_only = 0
            THEN CAST(SUM(CASE WHEN F.state = 0 AND F.is_read_only = 0
                               THEN CONVERT(bigint,F.SizePages)-F.UsedPages
                               ELSE 0 END)/128.0 AS decimal(19,3))
       END AS OnlineWritableFreeMiB
FROM F
JOIN sys.filegroups AS fg ON fg.data_space_id = F.data_space_id
GROUP BY fg.name, fg.is_default, fg.is_read_only, fg.is_autogrow_all_files
ORDER BY fg.name;
```

FreeMiB summiert die freien Seiten aller gewöhnlichen Datendateien der Gruppe. OnlineWritableFreeMiB beschränkt die Betrachtung auf Online-Dateien in einer beschreibbaren Gruppe. Ein unbekannter relevanter Messwert wird nicht durch null ersetzt. Das Fehlen von beschreibbaren Online-Dateien ist ein gesondert zu untersuchender Zustand.

Wenn andere Dateien derselben Gruppe noch eine Allokation aufnehmen können, ist eine volle einzelne NDF nicht zwangsläufig eine volle Dateigruppe. Proportional Fill verteilt Allokationen anhand des freien Platzes in den Dateien dieser Gruppe. Es leitet Allokationen aber nicht in andere Dateigruppen um. is_autogrow_all_files zeigt, ob gemeinsames Wachstum aller Dateien der Gruppe konfiguriert ist, was den erforderlichen Platz auf den Volumes beeinflusst.

Ich gehe auch nicht allein aufgrund des Namens FG_ARCHIVE davon aus, dass diese Gruppe schreibgeschützt ist. Entscheidend sind ihr tatsächlicher Zustand und die Verwendung archivierter Daten durch die Anwendung.

## 4. Schritt drei: In welche Dateigruppe gelangt die Partition?

Bei nicht partitioniertem Rowstore zeigt data_space_id auf eine Dateigruppe. Bei einem partitionierten Index identifiziert sie das Partitionsschema. Ein einfacher JOIN von sys.indexes mit sys.filegroups kann daher partitionierte Objekte auslassen.

Die folgende Abfrage ordnet Rowstore-Indizes und Heaps den Zieldateigruppen ihrer Partitionen zu. Sie zeigt außerdem die Partitionsfunktion und Bereichsgrenzen.

```sql
-- Logical rowstore partition destination (heap or B-tree).
SELECT s.name AS SchemaName, t.name AS TableName,
       COALESCE(i.name, N'(heap)') AS IndexName,
       p.partition_number, ds.name AS IndexDataSpace,
       sch.name AS PartitionScheme,
       pf.name AS PartitionFunction,
       pf.boundary_value_on_right AS IsRangeRight,
       lo.value AS LowerBoundary,
       hi.value AS UpperBoundary,
       fg.name AS RowstoreFilegroup
FROM sys.tables AS t
JOIN sys.schemas AS s ON s.schema_id = t.schema_id
JOIN sys.indexes AS i ON i.object_id = t.object_id
JOIN sys.partitions AS p
  ON p.object_id = i.object_id AND p.index_id = i.index_id
JOIN sys.data_spaces AS ds ON ds.data_space_id = i.data_space_id
LEFT JOIN sys.partition_schemes AS sch ON sch.data_space_id = i.data_space_id
LEFT JOIN sys.partition_functions AS pf ON pf.function_id = sch.function_id
LEFT JOIN sys.destination_data_spaces AS dds
  ON dds.partition_scheme_id = sch.data_space_id
 AND dds.destination_id = p.partition_number
LEFT JOIN sys.filegroups AS fg
  ON fg.data_space_id = COALESCE(dds.data_space_id, i.data_space_id)
LEFT JOIN sys.partition_range_values AS lo
  ON lo.function_id = pf.function_id AND lo.boundary_id = p.partition_number - 1
LEFT JOIN sys.partition_range_values AS hi
  ON hi.function_id = pf.function_id AND hi.boundary_id = p.partition_number
WHERE t.is_ms_shipped = 0 AND i.type IN (0,1,2)
  AND i.is_disabled = 0 AND i.is_hypothetical = 0
ORDER BY s.name, t.name, i.index_id, p.partition_number;
```

Bei RANGE RIGHT gehört die untere Grenze zur jeweiligen Partition, die obere zur nächsten; bei RANGE LEFT ist es umgekehrt. Die äußersten Partitionen und eventuelle tatsächliche NULL-Grenzwerte sind zu berücksichtigen. Anhand des Partitionsschlüsselwertes und der tatsächlichen Grenzen bestimme ich das Ziel des Schreibvorgangs. Jeder Index kann anders platziert sein.

### Tatsächliche Allokation statt nur geplanter Platzierung

Das Partitionsschema erklärt die Belegung nicht vollständig. LOB-Daten können separat platziert sein. Daher prüfe ich für die ausgewählte Gruppe tatsächliche Allokationseinheiten anhand von sys.allocation_units.data_space_id. @Filegroup wird auf die in der Warnung genannte Gruppe gesetzt.

```sql
-- Actual rowstore allocations aggregated by allocation-unit filegroup.
DECLARE @Filegroup sysname = N'FG_HOT'; -- Replace with the alerted filegroup.
IF NOT EXISTS (SELECT 1 FROM sys.filegroups WHERE name = @Filegroup)
    THROW 51001, 'Filegroup not found in current database.', 1;

SELECT TOP (50) fg.name AS AllocationFilegroup,
       s.name AS SchemaName, t.name AS TableName,
       COALESCE(i.name, N'(heap)') AS IndexName,
       p.partition_number, au.type_desc AS AllocationType,
       CAST(SUM(au.total_pages)/128.0 AS decimal(19,2)) AS ReservedMiB,
       CAST(SUM(au.used_pages)/128.0 AS decimal(19,2)) AS UsedMiB
FROM sys.allocation_units AS au
JOIN sys.partitions AS p
  ON (au.type IN (1,3) AND au.container_id = p.hobt_id)
  OR (au.type = 2 AND au.container_id = p.partition_id)
JOIN sys.indexes AS i
  ON p.object_id = i.object_id AND p.index_id = i.index_id
JOIN sys.tables AS t ON t.object_id = p.object_id
JOIN sys.schemas AS s ON s.schema_id = t.schema_id
JOIN sys.filegroups AS fg ON fg.data_space_id = au.data_space_id
WHERE fg.name = @Filegroup
  AND t.is_ms_shipped = 0 AND i.type IN (0,1,2)
  AND au.type IN (1,2,3) AND i.is_hypothetical = 0
GROUP BY fg.name, s.name, t.name, i.name, p.partition_number, au.type_desc
ORDER BY SUM(au.total_pages) DESC;
```

Die Verknüpfung über hobt_id gilt für IN_ROW_DATA und ROW_OVERFLOW_DATA, die über partition_id für LOB_DATA. Das Ergebnis listet die größten Rowstore-Allokationen der gewählten Dateigruppe auf, nicht die Verteilung einzelner Seiten zwischen Dateien. Columnstore, FILESTREAM und nicht alle internen Engine-Objekte werden erfasst; die Summe muss deshalb nicht der Gesamtbelegung der Gruppe entsprechen. Aufgeschobene Freigaben nach großen DDL-Operationen können das Bild ebenfalls beeinflussen.

## 5. Schritt vier: Warnung oder tatsächlicher Fehler?

| Symptom | Interpretation |
|---|---|
| FreePages = 0, Datei kann aber wachsen | Autogrowth-Risiko und Dauer bewerten; kein Beweis eines Ausfalls |
| Der Dateigruppe fehlt Platz für die erforderliche Allokation | Schreibvorgang oder Operation kann fehlschlagen |
| 1101 oder 1105 | Fehlgeschlagene Seiten- oder Speicherallokation in einer bestimmten Dateigruppe; Meldung lesen |
| 9002 | Problem mit dem Transaktionsprotokoll; andere Diagnose |

Ich prüfe das SQL Server Error Log, die Anwendungsprotokolle und den Zeitraum der Warnung. Bei Bedarf wiederhole ich die Suche in archivierten ERRORLOG-Dateien mit geändertem ersten Argument von sp_readerrorlog. Außerdem prüfe ich Dateiwachstumsereignisse im Monitoring oder mit Extended Events. Ein fehlender Eintrag im aktuellen ERRORLOG beweist nicht, dass kein Problem aufgetreten ist.

```sql
-- Error log searches, current SQL Server log only.
EXEC master.sys.sp_readerrorlog 0, 1, N'Error: 1101';
EXEC master.sys.sp_readerrorlog 0, 1, N'Error: 1105';
EXEC master.sys.sp_readerrorlog 0, 1, N'Autogrow';

-- Transaction log is a different problem.
SELECT d.recovery_model_desc, d.log_reuse_wait_desc,
       CAST(l.total_log_size_in_bytes/1048576.0 AS decimal(19,2)) AS LogSizeMiB,
       CAST(l.used_log_space_in_bytes/1048576.0 AS decimal(19,2)) AS LogUsedMiB,
       l.used_log_space_in_percent
FROM sys.databases AS d
CROSS JOIN sys.dm_db_log_space_usage AS l
WHERE d.database_id = DB_ID();
```

Das Lesen des Fehlerprotokolls erfordert entsprechende Berechtigungen, unter SQL Server 2022 VIEW ANY ERROR LOG. Bei einem LOG-Problem analysiere ich log_reuse_wait_desc und aktive Transaktionen, statt FILEPROPERTY für die LDF-Datei zu verwenden.

## 6. Schritt fünf: gefährliche Abhängigkeit von Autogrowth beseitigen

Wenn die Zielgruppe beschreibbar ist, Storage und MAXSIZE eine kontrollierte Erweiterung zulassen und der genehmigte Kapazitätsplan den Platz vorsieht, erwäge ich eine vorausschauende Vergrößerung. Normale Schreibvorgänge sollen nicht regelmäßig Dateiwachstum auf dem kritischen Anwendungspfad auslösen.

Im fiktiven Modell bleibt die Erweiterung von LabHot von 200 auf 210 GiB unter MAXSIZE von 240 GiB. Ein Wachstumsschritt von 1 GiB ist lediglich ein Testbeispiel, keine allgemeingültige Empfehlung. Der folgende Befehl ist absichtlich auskommentiert, damit das Diagnoseskript nichts verändert.

```sql
/*
 FICTIONAL LAB EXAMPLE ONLY - no change is executed.
 Current LabHot: 200 GiB, configured MAXSIZE: 240 GiB.
 Planned size: 210 GiB = 215040 MiB. Growth: 1 GiB.
 Recheck all limits, volumes, backup and maintenance approval first.

ALTER DATABASE [LabCapacity]
MODIFY FILE
(
    NAME = N'LabHot',
    SIZE = 215040MB,
    FILEGROWTH = 1024MB
);
*/
```

SIZE bezeichnet die **neue Gesamtgröße**, nicht den zusätzlichen Speicherplatz. FILEGROWTH bestimmt den nächsten automatischen Wachstumsschritt. Die Einheit MB von SQL Server entspricht in diesem Kontext MiB. Änderungen an MAXSIZE, das Hinzufügen einer Datei zur Zieldateigruppe oder die Storage-Erweiterung erfordern eine separate Freigabe.

Kleine Wachstumsschritte, etwa 1 MiB bei einer großen, stetig wachsenden Datei, können häufigere Erweiterungen und höhere Latenzen verursachen. Zu große Schritte können hingegen zu lange dauern oder den verfügbaren Platz überschreiten. Die Schrittgröße wähle ich anhand des beobachteten Wachstums, der Autogrowth-Dauer und der Reserve. Instant File Initialization kann beim Wachstum von Datendateien helfen; TDE verhindert diese Optimierung beispielsweise für Datendateien. Für das LOG gelten andere Regeln (SQL Server 2022 unterstützt IFI bei Autogrowth des Logs bis 64 MB). IFI allein löst das Problem nicht.

SHRINK führe ich nicht als Reaktion auf null freie Seiten aus. Das Verkleinern einer Datei erzeugt keinen neuen freien Platz innerhalb der Dateigruppe. MDF/NDF/LDF-Dateien werden nicht auf Betriebssystemebene gelöscht, und eine Archivgruppe setze ich nicht ohne Prüfung der Abhängigkeiten auf READ_ONLY.

## 7. Wie sollte eine sinnvolle Warnung aussehen?

Für jede beschreibbare Dateigruppe überwache ich separat:

- Freie Seiten und die Geschwindigkeit ihres Verbrauchs.
- Wachstumsmöglichkeiten unter aktuellem MAXSIZE und FILEGROWTH, Dateistatus und Gruppeneinstellungen.
- Freien Platz pro tatsächlichem Volume sowie Anzahl und Dauer der Autogrowth-Ereignisse.
- Fehler 1101/1105 und mögliche Auswirkungen auf die Anwendung.
- Geschätzte verbleibende Zeit bis zur Erschöpfung der Kapazität anhand des beobachteten Wachstums.

Wenn neue Daten nach FG_HOT gelangen und FG_ARCHIVE statisch bleiben soll, differenziere ich die Warnschwellen. Archivwarnungen deaktiviere ich nicht blind: Zuerst prüfe ich, ob verspätete INSERTs, Aufträge oder andere Indizes dort weiterhin Seiten allokieren.

## Fazit

Eine Warnung "0 MB free space" sollte eine Diagnose auslösen, nicht automatisch SHRINK oder Änderungen an allen Dateien. Ich prüfe die genaue Seitenzahl, die richtige Dateigruppe, tatsächliche Allokationen und die Wachstumsmöglichkeit. Das ergänzt die Kapazitätsplanung für REBUILD: Zuerst die Ursache der Warnung verstehen, dann das Budget größerer Operationen bewerten.

**Freier Speicherplatz auf dem Laufwerk ist nicht gleichbedeutend mit verfügbarem Platz für den nächsten Schreibvorgang in SQL Server.**

## Microsoft-Dokumentation

- [MSSQLSERVER_1101](https://learn.microsoft.com/en-us/sql/relational-databases/errors-events/mssqlserver-1101-database-engine-error)
- [MSSQLSERVER_1105](https://learn.microsoft.com/en-us/sql/relational-databases/errors-events/mssqlserver-1105-database-engine-error?view=sql-server-ver16)
- [FILEPROPERTY](https://learn.microsoft.com/en-us/sql/t-sql/functions/fileproperty-transact-sql?view=sql-server-ver16)
- [sys.database_files](https://learn.microsoft.com/en-us/sql/relational-databases/system-catalog-views/sys-database-files-transact-sql)
- [sys.dm_os_volume_stats](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-os-volume-stats-transact-sql)
- [Database files and filegroups](https://learn.microsoft.com/en-us/sql/relational-databases/databases/database-files-and-filegroups)
- [sys.allocation_units](https://learn.microsoft.com/en-us/sql/relational-databases/system-catalog-views/sys-allocation-units-transact-sql?view=sql-server-ver16)
- [Configure autogrow and autoshrink](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/database-file-operations/considerations-autogrow-autoshrink)
- [Instant file initialization](https://learn.microsoft.com/en-us/sql/relational-databases/databases/database-instant-file-initialization?view=sql-server-ver16)
- [sp_readerrorlog](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-readerrorlog-transact-sql?view=sql-server-ver16)
