---
title: "Backup-Historie in msdb hängt: Ursachen finden und die Aufbewahrung sicher verwalten"
date: 2026-12-27T22:35:00+01:00
draft: true
translationKey: "sql-server-msdb-backup-history-performance"
slug: "sql-server-msdb-langsame-backup-historie"
description: "Langsame Backup-Historie diagnostizieren: Waits, msdb-Größe, korrekte Joins von backupset und backupmediafamily, sp_delete_backuphistory und Aufbewahrung."
categories: ["SQL Server"]
tags: ["SQL Server 2022","msdb","Backup","Wiederherstellung","DBA","Performance","Aufbewahrung"]
---

## Das Backup funktioniert, aber die Historie antwortet nicht

Stell dir eine SQL-Server-Instanz mit Dutzenden Datenbanken vor. Die FULL-, DIFF- und LOG-Jobs laufen nach Richtlinie. Eines Tages benötigt die Prozedur zum Abruf der Backup-Historie ungewöhnlich viel Zeit.

Ist msdb schuld? Fehlt ein Index? Liegt eine Blockierung vor? Oder versucht die Anwendung, Hunderttausende Zeilen zu empfangen?

Zuvor habe ich erläutert, [warum ein erfolgreiches Backup keinen Restore garantiert](/de/posts/backup-erfolgreich-ist-restore-moeglich/). Hier interessieren mich die Performance des Historienkatalogs selbst und seine sichere Verwaltung. Die Beispiele gelten für SQL Server 2019/2022; Namen und Zahlen sind illustrativ und stammen nicht aus einer Produktionsmessung.

## 1. Hängt die Prozedur wirklich?

Zunächst ermittle ich den SPID in der Anwendung oder im Activity Monitor. In einer anderen Verbindung ersetze ich 0 durch diese Nummer, führe die Abfrage mehrfach aus und vergleiche die Stichproben.

```sql
DECLARE @SessionId int = 0; -- Set the affected session ID.

IF @SessionId <= 0
    THROW 50001, N'Set the affected session ID before running.', 1;

SELECT SYSDATETIMEOFFSET() AS ObservedAt,
       s.session_id, s.status AS SessionStatus,
       s.host_name, s.program_name, s.login_name,
       s.open_transaction_count,
       r.request_id, r.status AS RequestStatus, r.command,
       DB_NAME(r.database_id) AS RequestDatabase,
       r.start_time, r.cpu_time, r.total_elapsed_time,
       r.logical_reads, r.reads, r.writes, r.row_count,
       r.wait_type, r.wait_time, r.wait_resource,
       r.blocking_session_id,
       st.text AS BatchText
FROM sys.dm_exec_sessions AS s
LEFT JOIN sys.dm_exec_requests AS r ON r.session_id = s.session_id
OUTER APPLY sys.dm_exec_sql_text(r.sql_handle) AS st
WHERE s.session_id = @SessionId;
```

Beobachte den aktuellen Wait, den Blockierer und den Anstieg von CPU, Reads und Laufzeit. Fehlt ein aktiver Request, wartet der Client möglicherweise nicht mehr auf die Engine oder befindet sich in einer anderen Verarbeitungsphase. LEFT JOIN zeigt auch eine bestehende Sitzung ohne aktiven Request. SPIDs können wiederverwendet werden, daher prüfe die Sitzungsidentität.

| Beobachtung | Was prüfen? |
|---|---|
| LCK_M_S / LCK_M_* | Head Blocker, offene Transaktionen, paralleles Backup oder Cleanup |
| PAGEIOLATCH_* | Datenträgerlesevorgänge, I/O-Latenz, Ausführungsplan |
| ASYNC_NETWORK_IO | Anzahl zurückgegebener Zeilen und Ergebnisverarbeitung; nicht immer liegt es am Netzwerk |
| RESOURCE_SEMAPHORE | Memory Grant, Sortierung, Kardinalitätsschätzungen, parallele Last |
| RUNNABLE / steigende CPU | Kosten der Operatoren und Scheduler-Druck |
| Kein aktiver Request | Anwendungsverarbeitungszeit, Timeout und Client-Protokoll |

Eine einzelne Wait-Stichprobe beweist keine Ursache. Erfasse mehrere Beobachtungen und die vollständige Ereignisfolge. In SQL Server 2022 benötigt die Request-Diagnose in der Regel VIEW SERVER PERFORMANCE STATE; für msdb und ihre DMVs gelten gesonderte Berechtigungen. SQL-Text, Konten und Pfade können sensibel sein und sollten nicht aus der Produktion veröffentlicht werden.

## 2. Wie viel Platz benötigt die Historie in msdb tatsächlich?

msdb speichert unter anderem Backup- und Restore-Historie, SQL-Agent-Historie und weitere Betriebsdaten. Die Gesamtgröße der Datenbank weist nicht auf eine bestimmte problematische Tabelle hin.

Statt mit aufwendigen COUNT(*)-Abfragen über alle Tabellen zu beginnen, verwende ich Partitionsmetadaten und überprüfe die Lognutzung in msdb.

```sql
USE msdb;

SELECT OBJECT_SCHEMA_NAME(ps.object_id) AS SchemaName,
       OBJECT_NAME(ps.object_id) AS TableName,
       SUM(CASE WHEN ps.index_id IN (0,1)
                THEN ps.row_count ELSE 0 END) AS ApproxRows,
       SUM(ps.reserved_page_count) * 8.0 / 1024 AS ReservedMB,
       SUM(ps.used_page_count) * 8.0 / 1024 AS UsedMB
FROM sys.dm_db_partition_stats AS ps
WHERE ps.object_id IN
(
    OBJECT_ID(N'dbo.backupset'),
    OBJECT_ID(N'dbo.backupmediafamily'),
    OBJECT_ID(N'dbo.backupmediaset'),
    OBJECT_ID(N'dbo.backupfile'),
    OBJECT_ID(N'dbo.backupfilegroup'),
    OBJECT_ID(N'dbo.restorehistory'),
    OBJECT_ID(N'dbo.restorefile'),
    OBJECT_ID(N'dbo.restorefilegroup')
)
GROUP BY ps.object_id
ORDER BY ReservedMB DESC;

SELECT name, type_desc, size * 8.0 / 1024 AS FileSizeMB
FROM sys.database_files;

SELECT total_log_size_in_bytes / 1048576.0 AS LogSizeMB,
       used_log_space_in_bytes / 1048576.0 AS UsedLogMB,
       used_log_space_in_percent
FROM sys.dm_db_log_space_usage;
```

ApproxRows schätzt die Zeilen des Heaps beziehungsweise Clustered Index, ohne dieselben Zeilen in Nonclustered Indexes mehrfach zu zählen. Die Größenangabe umfasst alle Indizes des Objekts. MB in der Abfrage bezeichnet binäre Einheiten (MiB). Prüfe Daten- und Logdateigrößen sowie den tatsächlichen freien Platz auf den Volumes separat.

Es gibt keine universelle Grenze, ab der msdb zu groß ist. Wachstum, Ausführungspläne, verfügbare Kapazität und Aufbewahrungsanforderungen sind entscheidend.

## 3. Mit backupset beginnen, nicht mit der gesamten Prozedur

Enthält eine eigene Prozedur viele Joins, beginne mit einer eng eingegrenzten Abfrage für eine Datenbank und die vergangenen sieben Tage. Ersetze ExampleDatabase durch den tatsächlichen Datenbanknamen. Erfasse STATISTICS IO/TIME und den tatsächlichen Ausführungsplan unter kontrollierten Bedingungen.

```sql
DECLARE @DatabaseName sysname = N'ExampleDatabase';
DECLARE @Since datetime = DATEADD(day, -7, GETDATE());

SET STATISTICS IO ON;
SET STATISTICS TIME ON;

SELECT TOP (100)
       b.backup_set_id, b.database_name,
       b.backup_start_date, b.backup_finish_date,
       b.type, b.is_copy_only,
       b.backup_size, b.compressed_backup_size
FROM msdb.dbo.backupset AS b
WHERE b.database_name = @DatabaseName
  AND b.backup_finish_date >= @Since
ORDER BY b.backup_finish_date DESC, b.backup_set_id DESC;

SET STATISTICS TIME OFF;
SET STATISTICS IO OFF;
```

Das Bereichsprädikat auf backup_finish_date verwendet keine Funktion auf der Spalte. Der Optimizer kann einen geeigneten vorhandenen Index nutzen, garantiert sind weder Seek noch niedrige Kosten. TOP mit deterministischer Sortierung begrenzt das Ergebnis, nicht zwingend die gelesenen Zeilen. Gib nur die benötigten Spalten aus.

Läuft diese Abfrage schnell, untersuche den physischen Plan der vollständigen Prozedur, geschätzte und tatsächliche Zeilenzahlen, Sortierungen, Spills nach tempdb sowie Parameterunterschiede. Zerlege die Prozedur nur in sicher ausführbare Teilabfragen; führe nicht blind datenändernde Anweisungen aus.

## 4. Warum kann der Join mit backupmediafamily das Ergebnis vervielfachen?

backupset beschreibt einen Sicherungssatz. backupmediafamily beschreibt die zugehörigen Medienfamilien. Bei einem Striped Backup kann eine Sicherung über mehrere Geräte verteilt sein; bei gespiegelten Mediensätzen entsprechen zusätzliche Zeilen den Mirrors.

Illustratives Beispiel: 100 Sicherungssätze mit jeweils acht Geräten ohne Mirroring ergeben nach dem Join 800 Zeilen. Wird backup_size in diesem Ergebnis summiert, ist die Summe der Sicherungssatzgrößen achtfach überhöht. TOP (100) nach dem Join muss nicht 100 unterschiedliche Backups bedeuten.

Wähle zunächst 100 Sicherungssätze und zeige danach alle zugehörigen Medien.

```sql
DECLARE @DatabaseName sysname = N'ExampleDatabase';
DECLARE @Since datetime = DATEADD(day, -7, GETDATE());

;WITH RecentBackupSets AS
(
    SELECT TOP (100)
           b.backup_set_id, b.media_set_id, b.database_name,
           b.backup_start_date, b.backup_finish_date,
           b.type, b.is_copy_only, b.has_backup_checksums,
           b.backup_size, b.compressed_backup_size,
           b.position
    FROM msdb.dbo.backupset AS b
    WHERE b.database_name = @DatabaseName
      AND b.backup_finish_date >= @Since
    ORDER BY b.backup_finish_date DESC, b.backup_set_id DESC
)
SELECT b.*, m.family_sequence_number, m.mirror, m.physical_device_name
FROM RecentBackupSets AS b
LEFT JOIN msdb.dbo.backupmediafamily AS m
    ON m.media_set_id = b.media_set_id
ORDER BY b.backup_finish_date DESC, b.backup_set_id DESC,
         m.mirror, m.family_sequence_number;
```

Soll der Bericht eine Zeile pro Backup enthalten, verzichte auf Gerätedetails oder aggregiere sie nach media_set_id. LEFT JOIN erhält den Sicherungssatz auch dann, wenn kein passender Medieneintrag vorhanden ist.

physical_device_name ist eine historische Information, die von Backup- und Restore-Vorgängen gemeinsam verwendet wird. Sie beweist weder, dass die Datei noch existiert, noch dass der Pfad aktuell ist oder das verwendete Konto Zugriff hat. Für einen Restore müssen Medien, FILE-Position und LSN-Kette überprüft werden.

## 5. Monitoring soll eine Antwort liefern und nicht die ganze Historie

Wenn wir wissen möchten, wann zuletzt FULL, DIFF und LOG ausgeführt wurden, benötigen wir nicht die Details jedes Geräts. Dieses Beispiel betrachtet die letzten 30 Tage:

```sql
DECLARE @Since datetime = DATEADD(day, -30, GETDATE());

SELECT b.database_name,
       MAX(CASE WHEN b.type = 'D' AND b.is_copy_only = 0
                THEN b.backup_finish_date END) AS LastRegularFullInWindow,
       MAX(CASE WHEN b.type = 'I'
                THEN b.backup_finish_date END) AS LastDiffInWindow,
       MAX(CASE WHEN b.type = 'L'
                THEN b.backup_finish_date END) AS LastLogInWindow
FROM msdb.dbo.backupset AS b
WHERE b.backup_finish_date >= @Since
  AND b.type IN ('D', 'I', 'L')
GROUP BY b.database_name
ORDER BY b.database_name;
```

D bezeichnet ein vollständiges Datenbankbackup, I ein differenzielles Datenbankbackup und L ein Logbackup. COPY_ONLY ist bewusst aus der Spalte für reguläre FULL-Backups ausgeschlossen; ein Copy-Only-Full bleibt ein vollständiges Backup und kann separat überwacht werden.

NULL bedeutet, dass es im gewählten Zeitfenster keinen passenden Eintrag gibt, nicht, dass überhaupt kein Backup existiert. Datenbanken ohne passende Einträge erscheinen nicht. Ein Vollständigkeitsmonitor sollte die Ergebnisse mit dem Datenbankinventar verbinden und Recovery-Modell sowie Backup-Richtlinie berücksichtigen. MAX beweist weder eine durchgängige LSN-Kette noch das erreichbare RPO. In einer AG ist die Historie lokal auf der Instanz, die den Vorgang protokolliert; erhebe Daten von den relevanten Replikaten und Sicherungswerkzeugen.

## 6. Einen eigenen Index auf backupset hinzufügen?

Prüfe zunächst vorhandene Indizes und deren Spalten.

```sql
USE msdb;

SELECT OBJECT_NAME(i.object_id) AS TableName,
       i.name AS IndexName, i.type_desc, i.is_disabled,
       ic.key_ordinal, ic.is_included_column, ic.is_descending_key,
       c.name AS ColumnName
FROM sys.indexes AS i
LEFT JOIN sys.index_columns AS ic
    ON ic.object_id = i.object_id AND ic.index_id = i.index_id
LEFT JOIN sys.columns AS c
    ON c.object_id = ic.object_id AND c.column_id = ic.column_id
WHERE i.object_id IN
      (OBJECT_ID(N'dbo.backupset'), OBJECT_ID(N'dbo.backupmediafamily'))
ORDER BY i.object_id, i.index_id, ic.is_included_column,
         ic.key_ordinal, ic.index_column_id;
```

Erstelle nicht sofort einen Index allein aufgrund eines Missing-Index-Vorschlags. Backupset und backupmediafamily sind Tabellen einer Systemdatenbank, die SQL Server verwendet. Änderungen können Historieneinträge, Wartung, Upgrades und Support beeinflussen. Sie erfordern eine Bestätigung der Unterstützung für die konkrete Version, Tests und Genehmigung. In der Regel bevorzuge ich einen kleineren Berichtsbereich, bessere Abfragen, Aufbewahrung oder eine separate Berichtsdatenbank für Langzeitanalysen mit eigenen Indizes.

Verwende NOLOCK nicht als universelle Optimierung: Unbestätigte, doppelte oder fehlende Datensätze in einem Backup-Bericht können falsche Sicherheit vermitteln.

## 7. Wie bereinigen wir die Historie sicher?

Die wichtigste Regel: **Keine direkten DELETE-Anweisungen auf backupset, backupmediafamily oder deren verknüpfte Tabellen ausführen.** Microsoft bietet sp_delete_backuphistory an, die zusammengehörige Backup- und Restore-Historie verwaltet. Sie löscht keine physischen Backup-Dateien.

Lege zunächst die Aufbewahrung anhand von Recovery-, Audit- und Organisationsanforderungen fest. Falls historische Daten langfristigen Wert besitzen, exportiere den vereinbarten Umfang in ein separates Repository und überprüfe seine Vollständigkeit. Stelle vor Änderungen ein aktuelles, verifiziertes msdb-Backup sicher. Die 180 Tage unten sind nur ein Beispiel, keine allgemeine Empfehlung. Optionale Zählabfragen können große Tabellen scannen; führe sie zu einem geeigneten Zeitpunkt aus.

```sql
-- Optional estimate. May scan large history tables.
-- Execute independently in a controlled time window.
DECLARE @Cutoff datetime = DATEADD(day, -180, GETDATE());

SELECT @Cutoff AS IllustrativeCutoff,
       COUNT_BIG(*) AS BackupSetsOlderThanCutoff
FROM msdb.dbo.backupset
WHERE backup_finish_date < @Cutoff;

SELECT COUNT_BIG(*) AS RestoreEventsOlderThanCutoff
FROM msdb.dbo.restorehistory
WHERE restore_date < @Cutoff;
```

Diese Zahlen sagen weder die Anzahl aller gelöschten Zeilen noch die Laufzeit vorher. Die Prozedur berücksichtigt zusätzlich Sicherungssätze, Medien und verknüpfte Restore-Daten.

Hat sich über Jahre Historie angesammelt, plane eine schrittweise Bereinigung mit nacheinander genehmigten Stichtagen, beginnend mit dem ältesten Teil, und beobachte Logverbrauch, Blocking und Laufzeit. Jeder Aufruf kann dennoch eine große Transaktion sein; ein Kalenderintervall garantiert keine maximale Zeilenzahl. Fasse mehrere Aufrufe nicht in einer großen Transaktion zusammen.

```sql
-- Example only. No deletion executes by default.
-- Confirm retention, archive, verified msdb backup and maintenance window.
-- USE msdb;
-- DECLARE @ApprovedCutoff datetime = '20260101';
-- EXEC dbo.sp_delete_backuphistory @oldest_date = @ApprovedCutoff;
```

Der Code ist absichtlich auskommentiert. Nach Genehmigung des korrekten Stichtags und Wartungsfensters kann der Administrator die dokumentierte Prozedur oder History Cleanup Task verwenden. Dabei geht es um Metadatenaufbewahrung in msdb, nicht um die Aufbewahrung von .bak/.trn-Dateien. Physische Backups benötigen eine eigene Richtlinie, die notwendige Restore-Ketten erhält. Auch die Bereinigung der SQL-Agent-Historie ist eine separate Aufgabe und ersetzt nicht den Cleanup der Backup-Historie.

Prüfe danach Logzustand und Zeilenzahlen und wiederhole Abfragemessungen mit denselben Parametern. Führe nicht automatisch SHRINK aus: Freier Platz innerhalb einer Datei kann erneut genutzt werden. Halte die definierte Aufbewahrung in einem regelmäßigen Zeitplan ein, statt auf den nächsten Vorfall zu warten.

## 8. Entscheidungshilfe zur Diagnose

| Problem | Nächster Schritt |
|---|---|
| Prozedur scheint zu hängen | SPID und Waits in mehreren Stichproben kontrollieren |
| Hohe Kosten schon ohne Join | Plan, Prädikate, Statistiken, vorhandene Indizes |
| Viele Zeilen nach Join | backup_set_id und Medienfamilien trennen |
| msdb wächst | Metadaten, Log, vereinbarte Aufbewahrung |
| Langzeitanalysen nötig | Separate Berichtsdatenbank |
| Bereinigung erforderlich | sp_delete_backuphistory nach Aufbewahrungsprüfung |
| Letztes Backup sichtbar | Medien prüfen und tatsächlichen Restore testen |

Eine langsame Backup-Historie bedeutet nicht automatisch, dass msdb beschädigt ist oder einen neuen Index benötigt. Ermittle zuerst, wo Zeit verloren geht: in der Engine, durch Blocking, durch zu große Ergebnisse oder im Client. Entscheide erst danach über Änderungen an Abfrage, Bericht oder Aufbewahrung. Die Backup-Historie besteht aus Metadaten und ist keine Garantie für Wiederherstellbarkeit.

## Microsoft-Learn-Dokumentation

- [Backup history and header information](https://learn.microsoft.com/en-us/sql/relational-databases/backup-restore/backup-history-and-header-information-sql-server?view=sql-server-ver16)
- [backupset](https://learn.microsoft.com/en-us/sql/relational-databases/system-tables/backupset-transact-sql?view=sql-server-ver16)
- [backupmediafamily](https://learn.microsoft.com/en-us/sql/relational-databases/system-tables/backupmediafamily-transact-sql?view=sql-server-ver16)
- [sp_delete_backuphistory](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-delete-backuphistory-transact-sql?view=sql-server-ver16)
- [System tables](https://learn.microsoft.com/en-us/sql/relational-databases/system-tables/system-tables-transact-sql?view=sql-server-ver16)
- [History Cleanup Task](https://learn.microsoft.com/en-us/sql/relational-databases/maintenance-plans/history-cleanup-task-maintenance-plan?view=sql-server-ver16)
- [sys.dm_exec_requests](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-requests-transact-sql?view=sql-server-ver16)
- [sys.dm_db_partition_stats](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-db-partition-stats-transact-sql?view=sql-server-ver16)

Die Beispiele wurden anhand der Dokumentation und statisch geprüft; sie wurden nicht auf einer laufenden SQL-Server-Instanz ausgeführt.
