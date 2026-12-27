---
title: "Speicherausnahme bei RESTORE in SSMS – fehlt SQL Server wirklich Arbeitsspeicher?"
date: 2026-12-27T22:00:00+01:00
draft: true
translationKey: "sql-server-restore-memory-exception"
slug: "sql-server-restore-speicherausnahme-ssms"
description: "SSMS-Speicherausnahmen von RESTORE-Fehlern der Datenbank-Engine unterscheiden: DMVs, ERRORLOG, Backup-Prüfung, MOVE und Puffergrößen."
categories: ["SQL Server"]
tags: ["SQL Server 2022","SSMS","Backup","Wiederherstellung","Arbeitsspeicher","DBA","Troubleshooting"]
---

## SSMS meldet OutOfMemoryException. Ist die Wiederherstellung fehlgeschlagen?

Stell dir vor, du öffnest den Assistenten Restore Database, wählst eine .bak-Datei aus und erhältst eine Speicherausnahme. Häufig lautet die erste Reaktion: mehr RAM bereitstellen oder max server memory ändern.

Vorher sollten wir fragen: **Welcher Prozess hat den Fehler gemeldet?**

In [Das Backup war erfolgreich. Lässt sich die Datenbank auch wiederherstellen?](/de/posts/backup-erfolgreich-ist-restore-moeglich/) ging es bereits um Backup-Prüfung und Recovery-Tests. Hier steht ein konkretes Symptom im Mittelpunkt: eine Speicherausnahme bei der Arbeit mit RESTORE.

Die Beispiele sind für SQL Server 2019/2022 unter Windows in einem fiktiven Labor vorgesehen. Es handelt sich nicht um Messwerte aus einer Produktionsumgebung.

## 1. Zwei unterschiedliche Ebenen

SSMS ist ein Client. Die Wiederherstellung erfolgt im Prozess sqlservr.exe auf dem Zielserver. Die .bak-Datei wird weder vollständig in den Speicher von SSMS noch vollständig in den RAM der Engine geladen. SQL Server verarbeitet den Datenstrom mit I/O-Puffern und weiteren Strukturen.

| Symptom | Wo suchen? |
|---|---|
| System.OutOfMemoryException bei Geräteauswahl oder Anzeige der Backup-Liste | SSMS-Prozess, Assistent, Metadaten, Client-Protokoll |
| Engine-Fehler wie 701 oder 802 während RESTORE | SQL Server ERRORLOG, Serverressourcen und Konfiguration |
| Assistent reagiert nicht mehr | Zuerst über eine unabhängige Sitzung den Vorgang prüfen |
| Fehler 3013 | Vorherige Meldungen; meist Abbruch von RESTORE, nicht die Ursache |

Ältere SSMS-Versionen waren 32-Bit-Anwendungen mit begrenztem Prozessadressraum. Das darf nicht mit einer universellen 2-GB-Grenze oder einer maximalen Backup-Größe verwechselt werden. SSMS 21, erschienen 2025, ist eine 64-Bit-Anwendung; dies gilt auch für die neuere SSMS-Linie. Ein größerer Adressraum entschärft manche Probleme, schließt Speicherausnahmen aber nicht aus. Prüfe Help > About und den vollständigen Fehlertext.

## 2. Läuft RESTORE noch?

Starte nicht blind einen zweiten Restore. Stelle über ein anderes Fenster oder einen anderen Client eine Verbindung zur selben Instanz her:

```sql
SELECT
    SERVERPROPERTY('ServerName') AS InstanceName,
    SERVERPROPERTY('ProductVersion') AS ProductVersion,
    SERVERPROPERTY('Edition') AS Edition,
    SYSDATETIMEOFFSET() AS ObservedAt;

SELECT r.session_id, r.command, r.status, r.start_time,
       r.percent_complete,
       CAST(r.estimated_completion_time / 60000.0 AS decimal(19,2)) AS EstimatedMinutesRemaining,
       r.wait_type, r.wait_time, r.blocking_session_id,
       r.total_elapsed_time,
       s.host_name, s.program_name
FROM sys.dm_exec_requests AS r
LEFT JOIN sys.dm_exec_sessions AS s
    ON s.session_id = r.session_id
WHERE r.command LIKE N'RESTORE%'
ORDER BY r.start_time;
```

Beobachte mehrere Stichproben von percent_complete, wait_type und Laufzeit. Die geschätzte Restzeit in Minuten kann ungenau sein oder null betragen. Keine Ergebniszeile beweist weder Erfolg noch Fehler: Die Operation könnte beendet sein, nie gestartet worden sein oder wegen fehlender Berechtigungen unsichtbar sein. Ein Client-Absturz oder Verbindungsabbruch garantiert nicht, dass die Operation weiterläuft; prüfe die Engine.

Kontrolliere außerdem den Zustand der Zieldatenbank, den Restore-Verlauf und den aktuellen ERRORLOG. Ersetze den fiktiven Namen RestoreMemoryLab durch den tatsächlichen Namen.

```sql
SELECT name, state_desc, recovery_model_desc
FROM sys.databases
WHERE name = N'RestoreMemoryLab';

SELECT TOP (20)
    rh.restore_date, rh.destination_database_name,
    rh.restore_type, rh.recovery,
    bs.database_name AS SourceDatabase,
    bs.backup_start_date, bs.backup_finish_date
FROM msdb.dbo.restorehistory AS rh
LEFT JOIN msdb.dbo.backupset AS bs
    ON bs.backup_set_id = rh.backup_set_id
WHERE rh.destination_database_name = N'RestoreMemoryLab'
ORDER BY rh.restore_date DESC;

EXEC master.dbo.sp_readerrorlog 0, 1, N'Restore';
EXEC master.dbo.sp_readerrorlog 0, 1, N'Error: 701';
```

Der Restore-Verlauf kann frühere Operationen enthalten; vergleiche Zeitstempel und Datenbankzustand. Falls das Protokoll nach dem Fehler rotiert wurde, prüfe auch den passenden archivierten ERRORLOG. Die Filter sind nur ein Ausgangspunkt: Lies die vollständige Meldungsfolge rund um den Vorfall. In SQL Server 2022 erfordern diese DMVs in der Regel VIEW SERVER PERFORMANCE STATE (in älteren Versionen VIEW SERVER STATE); für ERRORLOG und msdb gelten gesonderte Berechtigungen. Verwende ein autorisiertes Diagnosekonto.

## 3. Wenn der Fehler von der Engine stammt: Speicher messen

Prüfe den Speicher des Hosts und des SQL-Server-Prozesses vor dem Vorgang, möglichst währenddessen und unmittelbar nach dem Vorfall:

```sql
SELECT SYSDATETIMEOFFSET() AS ObservedAt,
       total_physical_memory_kb / 1024.0 AS TotalPhysicalMB,
       available_physical_memory_kb / 1024.0 AS AvailablePhysicalMB,
       available_page_file_kb / 1024.0 AS AvailablePageFileMB,
       system_memory_state_desc
FROM sys.dm_os_sys_memory;

SELECT physical_memory_in_use_kb / 1024.0 AS SqlPhysicalMB,
       virtual_address_space_committed_kb / 1024.0 AS SqlVirtualCommittedMB,
       process_physical_memory_low,
       process_virtual_memory_low
FROM sys.dm_os_process_memory;

SELECT name, value_in_use
FROM sys.configurations
WHERE name IN (N'min server memory (MB)', N'max server memory (MB)');

SELECT TOP (15) type, SUM(pages_kb) / 1024.0 AS AllocatedPagesMB
FROM sys.dm_os_memory_clerks
GROUP BY type
ORDER BY SUM(pages_kb) DESC;
```

Ein einzelner Messwert beweist keinen Speicherdruck. Die Flags process_physical_memory_low / process_virtual_memory_low und der Verlauf des verfügbaren Speichers helfen bei der Analyse. Memory Clerks zeigen zugeordnete SQL-Server-Allokationen; die Summe von pages_kb ist nicht der gesamte Prozessspeicherverbrauch.

max server memory begrenzt nicht alle Allokationen von sqlservr.exe. Plane Reserven für Windows, andere Dienste, Backup-/Restore-Puffer und weitere Allokationen außerhalb dieser Einstellung ein. Erhöhe den Wert nicht reflexartig: Auf einem ausgelasteten Server kann das den Speicherdruck verstärken. Leere nicht den Plan-Cache und starte die Instanz nicht ohne Analyse und genehmigtes Wartungsfenster neu.

Auf dem Client untersuche ich Private Bytes und Commit des SSMS-Prozesses im Zusammenhang mit anderen Prozessen, dem Fehlerzeitpunkt und dem Windows-Anwendungs-/Systemprotokoll. SSMS als Administrator zu starten ändert weder Architektur noch RAM und gibt dem SQL-Server-Dienstkonto nicht automatisch Zugriffsrechte.

## 4. Backup prüfen und Zielpfade planen

Liegt das Problem in der GUI, verwende ich ein normales T-SQL-Abfragefenster oder sqlcmd. Ich beginne nicht mit WITH REPLACE.

Das Beispiel setzt ein einzelnes vollständiges Backup, genau ein Daten-/Logdateipaar und Backup-Prüfsummen voraus. Pfade, logische Namen und FILE = 1 sind fiktiv. Ermittle die tatsächlichen Werte aus den Metadaten.

```sql
RESTORE HEADERONLY
FROM DISK = N'X:\LabBackup\ExampleFull.bak';

RESTORE FILELISTONLY
FROM DISK = N'X:\LabBackup\ExampleFull.bak'
WITH FILE = 1;
```

HEADERONLY hilft bei der Auswahl der Position des Sicherungssatzes, des Typs, der Zeitstempel und HasBackupChecksums. FILELISTONLY zeigt logische Namen, ursprüngliche Pfade und Dateigrößen. Bei einem Striped Backup müssen alle benötigten DISK-Geräte angegeben werden, nicht nur die erste Datei.

Prüfe, ob das SQL-Server-Dienstkonto Zugriff auf Quelldatei und Zielverzeichnisse hat. Lokale Pfade beziehen sich auf den Host der Engine, nicht auf den Client. Bei UNC-Pfaden sind Freigabe- und NTFS-Rechte zu kontrollieren. Beachte die tatsächlichen Größen aller Dateien aus FILELISTONLY, freien Platz auf den Zielvolumes und Wachstumsreserven. Ein komprimiertes Backup mit 100 GiB bedeutet nicht, dass die wiederhergestellte Datenbank 100 GiB belegt.

Eine ältere Engine kann kein Backup einer neueren Engine-Version wiederherstellen. Verschlüsselte Backups oder TDE können das passende Zertifikat beziehungsweise den passenden Schlüssel mit privatem Schlüssel erfordern. Fehler bei Zugriffsrechten, Medienlesevorgängen, Dateikollisionen, Speicherplatz und Verschlüsselung haben eigene Meldungen. Wir sollten sie nicht allein aufgrund ihres Auftretens im Assistenten als OOM einstufen.

## 5. VERIFYONLY ist kein Recovery-Test

Für das Beispiel mit HasBackupChecksums = 1:

```sql
RESTORE VERIFYONLY
FROM DISK = N'X:\LabBackup\ExampleFull.bak'
WITH FILE = 1, CHECKSUM, STOP_ON_ERROR,
     MOVE N'ExampleData' TO N'D:\LabData\RestoreMemoryLab.mdf',
     MOVE N'ExampleLog'  TO N'L:\LabLog\RestoreMemoryLab.ldf';
```

Enthält das Backup keine Prüfsummen, darf CHECKSUM nicht erzwungen werden: Führe eine geeignete Prüfung durch und plane ein Test-Restore. STOP_ON_ERROR bricht die Prüfung bei einem erkannten Fehler ab. MOVE in VERIFYONLY hilft bei der Prüfung geplanter Ziele und möglicher Kollisionen, erstellt aber noch keine Datenbankdateien. VERIFYONLY prüft die Lesbarkeit und Vollständigkeit des Sicherungssatzes sowie vorhandene Prüfsummen, nicht die vollständige logische Datenstruktur.

Nach erfolgreicher Prüfung stelle ich in einer isolierten Laborinstanz eine **neue** Datenbank wieder her. Vorher ist manuell zu kontrollieren, dass die Zieldateien auch im Dateisystem nicht vorhanden sind, die Pfade stimmen und jede Datei ihre MOVE-Option hat. Die folgenden Schutzabfragen prüfen Datenbanken und in der Instanz registrierte Dateien, nicht das Dateisystem.

```sql
USE master;

IF DB_ID(N'RestoreMemoryLab') IS NOT NULL
    THROW 50001, N'Destination database already exists. Stop.', 1;

IF EXISTS
(
    SELECT 1
    FROM sys.master_files
    WHERE physical_name IN
    (
        N'D:\LabData\RestoreMemoryLab.mdf',
        N'L:\LabLog\RestoreMemoryLab.ldf'
    )
)
    THROW 50002, N'Target file already registered. Stop.', 1;

RESTORE DATABASE [RestoreMemoryLab]
FROM DISK = N'X:\LabBackup\ExampleFull.bak'
WITH FILE = 1,
     MOVE N'ExampleData' TO N'D:\LabData\RestoreMemoryLab.mdf',
     MOVE N'ExampleLog'  TO N'L:\LabLog\RestoreMemoryLab.ldf',
     CHECKSUM, STOP_ON_ERROR, RECOVERY, STATS = 5;
```

WITH REPLACE wird nicht verwendet; eine bestehende Datenbank wird nicht überschrieben. RECOVERY ist für die eigenständige Wiederherstellung eines vollständigen Backups geeignet. In einer FULL + DIFF + LOG-Kette wird NORECOVERY in den geeigneten Schritten verwendet und erst der letzte Schritt mit RECOVERY abgeschlossen.

Mit klassischem sqlcmd und korrekt konfigurierter Windows-Authentifizierung lässt sich ein gespeichertes, überprüftes Skript beispielsweise mit `sqlcmd -S "LABSQL" -E -b -i "RestoreLab.sql"` starten. Die Option -b ermöglicht einen von null verschiedenen Exitcode bei Fehlern; speichere auch die vollständigen Meldungen. Deaktiviere die TLS-Zertifikatsprüfung nicht nur, um die Verbindung herzustellen.

## 6. BUFFERCOUNT und MAXTRANSFERSIZE: Wie viel Speicher?

Häufig werden vermeintlich optimale Einstellungen mit vielen Puffern und 4 MiB Transfergröße übernommen. Die RESTORE-Dokumentation beschreibt einen einfachen Zusammenhang: Der nominale Pufferbedarf ist BUFFERCOUNT × MAXTRANSFERSIZE.

```sql
SELECT
    BufferCount,
    MaxTransferMiB,
    BufferCount * MaxTransferMiB AS NominalBufferMiB
FROM (VALUES (64, 1), (128, 4), (256, 4), (512, 4))
    AS v(BufferCount, MaxTransferMiB);
```

512 × 4 MiB ergibt allein für Puffer 2048 MiB. Das ist keine vollständige Prognose des RAM-Bedarfs; weitere Strukturen und parallele Operationen benötigen ebenfalls Speicher. Eine zu hohe Pufferzahl kann selbst einen Allokationsfehler verursachen.

Übernimm keine Werte eines großen Servers ohne Messungen. Beginne unter kontrollierten Bedingungen mit den Standardwerten und ändere anschließend jeweils einen Parameter. Miss Laufzeit, Speicherbedarf, I/O und CPU-Last. Berücksichtige FILESTREAM und In-Memory OLTP: Laut Dokumentation sollte MAXTRANSFERSIZE beim Restore mindestens so groß sein wie beim Backup. Ein größerer Transfer beschleunigt den Restore nicht zwangsläufig.

## 7. Bestätigen, dass das Problem gelöst ist

```sql
SELECT name, state_desc
FROM sys.databases
WHERE name = N'RestoreMemoryLab';

-- Run separately on the isolated restored copy:
-- DBCC CHECKDB (N'RestoreMemoryLab') WITH NO_INFOMSGS, ALL_ERRORMSGS;
```

ONLINE ist bei einer eigenständig wiederhergestellten Kopie erforderlich, beweist aber keine Integrität. Führe nach Recovery ein vollständiges DBCC CHECKDB auf der isolierten Kopie aus, prüfe die erwarteten Daten und teste die Anwendungsverbindung. Plane den Aufwand von CHECKDB für Zeit, I/O und tempdb ein. Dokumentiere die tatsächliche Wiederherstellungsdauer, die vollständigen Meldungen und Prüfergebnisse, nicht nur das Verschwinden des GUI-Fehlers.

## 8. Entscheidungshilfe zur Diagnose

| Beobachtung | Nächster Schritt |
|---|---|
| SSMS stürzt ab, unabhängiges T-SQL funktioniert | Client aktualisieren und untersuchen; vollständigen Fehler bewahren |
| RESTORE läuft | Fortschritt beobachten, Anweisung nicht duplizieren |
| Engine meldet 701/802 | Speicherstichproben, Fehlerprotokoll und Transferparameter erfassen |
| .bak nicht lesbar | Pfad, Rechte, alle Geräte und Medium prüfen |
| Zu wenig Platz oder Kollision | Alle MOVE-Ziele planen und tatsächlichen freien Platz prüfen |
| VERIFYONLY erfolgreich | Vollständigen Test-Restore, CHECKDB und Anwendungstests durchführen |
| 3013 ohne Kontext | Vorherige ursächliche Fehlermeldung lesen |

Eine Speicherausnahme von SSMS ist nicht automatisch ein Speichermangel von SQL Server. Die Backup-Dateigröße bestimmt nicht den RAM-Bedarf. Für einen DBA zählt der tatsächliche Vorgang der Engine, die vollständige Meldungsfolge und das nachgewiesene Recovery-Ergebnis, nicht die Farbe oder der Zustand des Assistenten.

## Microsoft-Learn-Dokumentation

- [SSMS 21 release notes](https://learn.microsoft.com/en-us/ssms/release-notes-21)
- [Troubleshoot SQL Server backup and restore operation issues](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/backup-restore/backup-restore-operations)
- [Restore a database to a new location](https://learn.microsoft.com/en-us/sql/relational-databases/backup-restore/restore-a-database-to-a-new-location-sql-server?view=sql-server-ver16)
- [RESTORE arguments](https://learn.microsoft.com/en-us/sql/t-sql/statements/restore-statements-arguments-transact-sql?view=sql-server-ver16)
- [RESTORE VERIFYONLY](https://learn.microsoft.com/en-us/sql/t-sql/statements/restore-statements-verifyonly-transact-sql?view=sql-server-ver16)
- [Troubleshoot memory issues](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/performance/troubleshoot-memory-issues)
- [MSSQLSERVER_701](https://learn.microsoft.com/en-us/sql/relational-databases/errors-events/mssqlserver-701-database-engine-error?view=sql-server-ver16)
- [Server memory configuration](https://learn.microsoft.com/en-us/sql/database-engine/configure-windows/server-memory-server-configuration-options?view=sql-server-ver16)
- [sys.dm_exec_requests](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-requests-transact-sql?view=sql-server-ver16)
- [sys.sp_readerrorlog](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-readerrorlog-transact-sql?view=sql-server-ver16)

Die Beispiele wurden anhand der Dokumentation geprüft; sie wurden nicht auf einer laufenden SQL-Server-Instanz ausgeführt.
