---
title: "Wer blockiert eine Tabelle in SQL Server? Vom Lock zum Head Blocker"
date: 2026-12-27T22:22:00+01:00
draft: true
translationKey: "sql-server-find-table-head-blocker"
slug: "sql-server-wer-blockiert-tabelle-head-blocker"
description: "Blocking-Diagnose per DMV: Sitzungsketten, inaktive Head Blocker, offene Transaktionen und korrekte Zuordnung von OBJECT-, KEY-, PAGE- und RID-Ressourcen."
categories: ["SQL Server"]
tags: ["SQL Server 2022","Blocking","Sperren","Head Blocker","DBA","T-SQL"]
---

## Wer blockiert meine Tabelle?

Das ist eine der häufigsten Fragen an einen DBA. Meist besteht der erste Schritt darin, den SPID aus blocking_session_id zu lesen. Zeigt diese Nummer wirklich die Ursache des Vorfalls?

In [Blocking, Lock Waits und Timeouts](/de/posts/blocking-lock-waits-timeouts/) habe ich die Korrelation dieser drei Phänomene erläutert. Hier gehen wir weiter: von einer konkreten Tabelle, einem Index und einer Ressource zur eigentlichen Sitzung und ihrer offenen Transaktion.

Die Beispiele richten sich an SQL Server 2019/2022 und Rowstore-Tabellen. Die Diagnoseabfragen sind bis auf eine lokale temporäre Tabelle schreibgeschützt. Führe das Labor nur in einer neuen, leeren Testdatenbank aus, niemals in Produktion.

## 1. Wer wartet auf wen?

Zunächst untersuche ich die Beziehungen auf Instanzebene und nicht nur in einer ausgewählten Datenbank. Eine Sitzung kann Sperren in mehreren Datenbanken halten.

```sql
SELECT SYSDATETIMEOFFSET() AS ObservedAt,
       r.session_id AS WaitingSessionId,
       r.request_id,
       r.blocking_session_id AS BlockingSessionId,
       DB_NAME(r.database_id) AS RequestDatabase,
       r.wait_type, r.wait_time AS WaitMs, r.wait_resource,
       ws.login_name AS WaitingLogin,
       ws.host_name AS WaitingHost,
       bs.login_name AS BlockingLogin,
       bs.host_name AS BlockingHost,
       bs.program_name AS BlockingProgram,
       bs.status AS BlockingSessionStatus,
       bs.open_transaction_count AS BlockingOpenTransactions,
       wt.text AS WaitingBatch
FROM sys.dm_exec_requests AS r
LEFT JOIN sys.dm_exec_sessions AS ws
    ON ws.session_id = r.session_id
LEFT JOIN sys.dm_exec_sessions AS bs
    ON bs.session_id = r.blocking_session_id
OUTER APPLY sys.dm_exec_sql_text(r.sql_handle) AS wt
WHERE r.blocking_session_id <> 0
ORDER BY r.wait_time DESC, r.session_id;
```

Dies ist eine Momentaufnahme der aktuellen Anforderungen. LEFT JOIN auf sys.dm_exec_sessions erhält auch Fälle ohne passende aktive Sitzung. Der Blockierer muss keinen aktiven Request besitzen. WaitingBatch enthält den Batchtext, nicht zwingend die exakte aktuelle Anweisung. RequestDatabase beschreibt den Kontext der Anforderung und nicht garantiert die Datenbank der gesperrten Ressource.

| blocking_session_id | Interpretation |
|---|---|
| 0 / NULL | Kein identifizierter Blockierer |
| > 0 | Sitzungs-ID |
| -2 | Verwaiste verteilte Transaktion |
| -3 | Deferred-Recovery-Transaktion |
| -4 | Latch-Eigentümer vorübergehend nicht bestimmbar |
| -5 | Eigentümer dieses Latch-Typs wird nicht verfolgt |

Negative Werte sind keine Benutzer-SPIDs. Nicht jedes Warten ist eine Tabellensperre. LCK_M_*-Waits beziehen sich auf Locks; ein Latch ist ein anderer Synchronisierungsmechanismus. Das Fehlen eines positiven SPID schließt ein Problem nicht aus.

In SQL Server 2022 benötigen diese DMVs in der Regel VIEW SERVER PERFORMANCE STATE (in älteren Versionen VIEW SERVER STATE); die Sichtbarkeit von Metadaten und Texten kann weiter eingeschränkt sein. Ergebnisse können sensible Anmeldenamen, Hostnamen und SQL-Texte enthalten. Bewahre sie geschützt auf.

## 2. Blocking-Baum: Sitzung 71 muss nicht die Ursache sein

Fiktives Beispiel: 74 wartet auf 71, 71 auf 65. Wird 71 beendet, ist das Problem mit 65 nicht gelöst. Zuerst speichere ich die Sitzungsbeziehungen in #temp und suche positive Wurzelkandidaten: blockierende Sitzungen, die selbst nicht auf eine identifizierte Ressource warten.

```sql
DROP TABLE IF EXISTS #SqlManiakBlockingEdges;

SELECT DISTINCT
       CONVERT(int, session_id) AS Waiter,
       CONVERT(int, blocking_session_id) AS Blocker
INTO #SqlManiakBlockingEdges
FROM sys.dm_exec_requests
WHERE blocking_session_id <> 0
  AND session_id <> blocking_session_id;

;WITH Roots AS
(
    SELECT DISTINCT e.Blocker AS RootSessionId
    FROM #SqlManiakBlockingEdges AS e
    WHERE e.Blocker > 0
      AND NOT EXISTS
      (
          SELECT 1 FROM #SqlManiakBlockingEdges AS x
          WHERE x.Waiter = e.Blocker
      )
),
Tree AS
(
    SELECT RootSessionId, RootSessionId AS SessionId,
           CAST(0 AS int) AS Depth,
           CAST('/' + CONVERT(varchar(12), RootSessionId) + '/'
                AS varchar(8000)) AS SessionPath
    FROM Roots
    UNION ALL
    SELECT t.RootSessionId, e.Waiter, t.Depth + 1,
           CAST(t.SessionPath + CONVERT(varchar(12), e.Waiter) + '/'
                AS varchar(8000))
    FROM Tree AS t
    JOIN #SqlManiakBlockingEdges AS e ON e.Blocker = t.SessionId
    WHERE t.Depth < 32
      AND CHARINDEX('/' + CONVERT(varchar(12), e.Waiter) + '/',
                    t.SessionPath) = 0
)
SELECT t.RootSessionId, t.SessionId, t.Depth, t.SessionPath,
       s.status, s.login_name, s.host_name, s.program_name,
       s.open_transaction_count
FROM Tree AS t
LEFT JOIN sys.dm_exec_sessions AS s ON s.session_id = t.SessionId
ORDER BY t.RootSessionId, t.SessionPath
OPTION (MAXRECURSION 100);
```

Depth = 0 bezeichnet einen möglichen Head Blocker. Weitere Ebenen zeigen direkt oder indirekt blockierte Sitzungen. Ein Tiefenlimit von 32 und die Pfadprüfung unterbinden unbegrenzte Schleifen. Es ist eine Momentaufnahme auf Sitzungsebene; MARS und Parallelität können mehrere Beziehungen erzeugen. Eine Kette ohne Wurzel (etwa bei einem Zyklus oder negativen Bezeichner) erfordert die Analyse der ursprünglichen Kanten und der Wartebeziehungen einzelner Tasks. Dies ist keine atomare Momentaufnahme sämtlicher DMVs und kein Deadlock-Detektor.

## 3. Sleeping und trotzdem blockierend

Dieser Fall ist besonders wichtig. Ein Client führt UPDATE innerhalb einer Transaktion aus und bleibt anschließend ohne COMMIT oder ROLLBACK inaktiv. Die Sitzung kann in dm_exec_requests fehlen, obwohl sie Sperren hält. In derselben Diagnosesitzung prüfe ich nach dem Erstellen von #SqlManiakBlockingEdges:

```sql
SELECT s.session_id, s.status, s.is_user_process,
       s.login_name, s.host_name, s.program_name,
       s.login_time, s.last_request_start_time, s.last_request_end_time,
       s.open_transaction_count,
       ib.event_info AS LastSubmittedInput
FROM sys.dm_exec_sessions AS s
OUTER APPLY sys.dm_exec_input_buffer(s.session_id, NULL) AS ib
WHERE EXISTS
(
    SELECT 1 FROM #SqlManiakBlockingEdges AS e
    WHERE e.Blocker = s.session_id
)
ORDER BY s.open_transaction_count DESC, s.session_id;

SELECT st.session_id, atr.transaction_id, atr.name,
       atr.transaction_begin_time, atr.transaction_state,
       DB_NAME(dt.database_id) AS TransactionDatabase,
       dt.database_transaction_log_bytes_used,
       dt.database_transaction_log_bytes_reserved
FROM sys.dm_tran_session_transactions AS st
JOIN sys.dm_tran_active_transactions AS atr
    ON atr.transaction_id = st.transaction_id
LEFT JOIN sys.dm_tran_database_transactions AS dt
    ON dt.transaction_id = atr.transaction_id
WHERE EXISTS
(
    SELECT 1 FROM #SqlManiakBlockingEdges AS e
    WHERE e.Blocker = st.session_id
)
ORDER BY atr.transaction_begin_time, st.session_id;
```

LastSubmittedInput muss nicht die ursprüngliche Anweisung sein, die die Sperre erworben hat. Es ist der zuletzt verfügbare Input Buffer, keine vollständige Anweisungshistorie der Transaktion. Ermittle session_id, login_time, Konto, Anwendung, Transaktions-ID und Alter sowie Logverbrauch pro Datenbank. Die protokollierten Bytes sind ein Hinweis auf den Arbeitsumfang, keine genaue Prognose der Rollback-Dauer. Eine Transaktion kann mehreren Sitzungen zugeordnet sein, eine Sitzung mehreren Transaktionen.

Prüfe nach einer Verzögerung login_time und den aktuellen Zustand erneut: SPIDs können wiederverwendet werden.

## 4. Wie ordnet man Locks korrekt einer Tabelle zu?

Viele Skripte verwenden OBJECT_NAME(resource_associated_entity_id) unabhängig vom Ressourcentyp. Das ist falsch. Auch das Parsen von wait_resource oder resource_description ist keine universelle Zuordnungsmethode. Die Spalten resource_database_id und resource_description gehören zu dm_tran_locks, nicht zu dm_exec_requests.

| resource_type | Bedeutung von resource_associated_entity_id |
|---|---|
| OBJECT | object_id in resource_database_id |
| KEY | hobt_id aus sys.partitions |
| PAGE / RID | hobt_id, falls verfügbar |
| HOBT / OIB | hobt_id |
| ALLOCATION_UNIT | allocation_unit_id aus sys.allocation_units |

KEY bezeichnet eine Index- oder Partitionsstruktur (HoBt), keine Tabellen-ID. ALLOCATION_UNIT erfordert eine separate Zuordnung von Allokationseinheiten; für andere Mechanismen wie Columnstore oder neueres Optimized Locking gelten andere Regeln.

Wähle die Datenbank mit der Tabelle. Ersetze dbo.BlockingLab durch das relevante Objekt und führe das Skript aus. Die Zuordnung über lock_owner_address korreliert einen beobachteten Task-Wait mit einer Lock-Anforderung; sie ersetzt weder die Blocking-Beziehung noch die vollständige Ressourcenanalyse.

```sql
DECLARE @TargetObjectId int = OBJECT_ID(N'dbo.BlockingLab', N'U');

IF @TargetObjectId IS NULL
    THROW 50001, N'Table not found or metadata not visible in current database.', 1;

SELECT DB_NAME(l.resource_database_id) AS ResourceDatabase,
       OBJECT_SCHEMA_NAME(@TargetObjectId) AS SchemaName,
       OBJECT_NAME(@TargetObjectId) AS TableName,
       i.name AS IndexName, p.index_id, p.partition_number,
       l.resource_type, l.resource_subtype,
       l.resource_associated_entity_id, l.resource_description,
       l.request_session_id, l.request_mode, l.request_status,
       l.request_owner_type, l.request_owner_id,
       w.blocking_session_id AS ObservedTaskBlocker,
       w.wait_duration_ms AS TaskWaitMs, w.wait_type AS TaskWaitType
FROM sys.dm_tran_locks AS l
LEFT JOIN sys.partitions AS p
    ON l.resource_database_id = DB_ID()
   AND l.resource_type IN (N'KEY', N'PAGE', N'RID', N'HOBT', N'OIB')
   AND l.resource_associated_entity_id = p.hobt_id
LEFT JOIN sys.indexes AS i
    ON i.object_id = p.object_id
   AND i.index_id = p.index_id
LEFT JOIN sys.dm_os_waiting_tasks AS w
    ON w.resource_address = l.lock_owner_address
   AND w.session_id = l.request_session_id
WHERE l.resource_database_id = DB_ID()
  AND
  (
      (l.resource_type = N'OBJECT'
       AND l.resource_associated_entity_id = @TargetObjectId)
      OR p.object_id = @TargetObjectId
  )
ORDER BY l.request_session_id, l.request_status, l.resource_type;
```

Nicht jeder GRANTED-Lock verursacht Blocking. S, X, U, IX, IS und Schemasperren haben unterschiedliche Kompatibilitätsregeln. WAIT bedeutet Warten auf die Erteilung, CONVERT das Warten auf eine Änderung einer bereits gewährten Sperre. Es gibt auch Low-Priority-Status. Mehrere Sperren am selben Objekt können unterschiedliche Ressourcen betreffen. Für eine vollständige Zuordnung müssen die identifizierenden Ressourcenmerkmale im Datenbankkontext übereinstimmen.

Die Abfrage löst bewusst nicht alle Ressourcentypen auf und rät nicht, welcher Tabelle die Sperre gehört, wenn HoBt fehlt. Solche PAGE/RID-Ressourcen werden separat geprüft:

```sql
SELECT TOP (100)
       request_session_id, resource_type,
       resource_description, resource_associated_entity_id,
       request_mode, request_status
FROM sys.dm_tran_locks
WHERE resource_database_id = DB_ID()
  AND resource_type IN (N'PAGE', N'RID')
  AND COALESCE(resource_associated_entity_id, 0) = 0
ORDER BY request_session_id, resource_type;
```

Weitere Untersuchungen können die Ermittlung von file_id und page_id und die Prüfung von Seitenmetadaten erfordern, etwa mit sys.dm_db_page_info ab SQL Server 2019. Weise diese Sperren nicht allein aufgrund einer Null einer Tabelle zu. Fehlt ein Zuordnungsergebnis, ist das kein Beweis für fehlendes Blocking.

## 5. Labor: Head Blocker ohne aktiven Request

Erstelle eine leere Labordatenbank und wähle sie in drei separaten SSMS-Verbindungen (A, B, C) aus. Lege in einer der Verbindungen die Tabelle einmal an:

```sql
CREATE TABLE dbo.BlockingLab
(
    Id int NOT NULL PRIMARY KEY CLUSTERED,
    CounterValue int NOT NULL
);
INSERT INTO dbo.BlockingLab (Id, CounterValue)
VALUES (1, 0), (2, 0);
```

In der neuen Verbindung A:

```sql
-- Session A: fresh lab connection
IF @@TRANCOUNT <> 0
    THROW 50002, N'Use a fresh connection with no transaction.', 1;

BEGIN TRANSACTION;
UPDATE dbo.BlockingLab SET CounterValue = CounterValue + 1 WHERE Id = 1;
SELECT @@SPID AS SessionA, @@TRANCOUNT AS OpenTransactions;
-- Leave the transaction open briefly for the lab. Do not disconnect.
```

Nach dem Batch bleibt in A eine offene Transaktion. Jetzt in der neuen Verbindung B:

```sql
-- Session B: another fresh lab connection
IF @@TRANCOUNT <> 0
    THROW 50003, N'Use a fresh connection with no transaction.', 1;

SET LOCK_TIMEOUT 60000;

BEGIN TRY
    BEGIN TRANSACTION;
    UPDATE dbo.BlockingLab SET CounterValue = CounterValue + 10 WHERE Id = 1;
    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_MESSAGE() AS ErrorMessage;
END CATCH;

SET LOCK_TIMEOUT -1;
```

Das zweite UPDATE sollte auf die von A geänderte Ressource warten. UPDATE auf beiden Seiten zeigt den Schreibkonflikt auch bei aktiviertem RCSI. B hat ein Timeout von 60 Sekunden und rollt die eigene Transaktion unabhängig vom Ergebnis zurück; nach einem Lock-Timeout ist Fehler 1222 zu erwarten.

Führe in Verbindung C während des Wartens die Abschnitte 1–4 in der angegebenen Reihenfolge aus. Erwartet: B zeigt A als Blockierer, A kann sleeping sein und hat eine offene Transaktion; der Baum identifiziert A als Wurzel und die Tabelle zeigt Locks, deren genaue Granularität und Modi vom Plan und der Engine abhängen. Dies sind erwartete Ergebnisse, keine Messwerte einer laufenden Instanz.

Kehre anschließend zwingend zur gleichen Verbindung A zurück und rolle die Transaktion zurück:

```sql
-- Session A only, on the same connection used for the lab:
IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
SELECT @@SPID AS SessionA, @@TRANCOUNT AS OpenTransactions;
```

Prüfe, ob B abgeschlossen wurde, und wiederhole die Diagnose. Wenn das Labor unterbrochen wird, stelle sicher, dass die Transaktionen in beiden Fenstern beendet sind; lasse sie nicht offen.

## 6. Sollten wir den Blockierer automatisch mit KILL beenden?

Nein. Sammle zunächst Belege und bewerte die Anzahl und Dauer blockierter Anforderungen, offene Transaktionen und geschäftliche Auswirkungen. Vorzugsweise beendet die Anwendung ihre Transaktion gemeinsam mit dem Verantwortlichen ordnungsgemäß.

KILL ist eine letzte, ausdrücklich genehmigte Maßnahme. Systemsitzungen und negative Bezeichner dürfen nicht wie gewöhnliche Benutzer-SPIDs behandelt werden. Prüfe vor dem Eingriff, ob es noch dieselbe Sitzung ist (login_time, Host, Programm, Transaktion). Ein Rollback kann lange dauern und weiter Sperren halten; der Fortschritt eines bereits laufenden Rollbacks lässt sich mit KILL <session_id> WITH STATUSONLY beobachten. Wiederhole gewöhnliches KILL nicht blind. Ersetze Abfragen auch nicht nur zur Beseitigung eines Alarms durch NOLOCK: Das kann zu falschen Daten führen.

## 7. Von der Momentaufnahme zur Historie

DMVs zeigen den aktuellen Zustand. Bei wiederkehrenden Vorfällen nutze ich periodische, leichtgewichtige Stichproben, korreliere Anwendungs-Timeouts und verwende Extended Events (blocked_process_report nach bewusster Konfiguration von blocked process threshold). Berichte werden nicht für alle Wait-Typen erstellt. Ein Deadlock ist ein Abhängigkeitszyklus, den die Engine durch Auswahl eines Opfers auflöst. Als Beleg dient xml_deadlock_report, nicht allein der Snapshot-Baum.

**Entscheidend:** Die ID des Blockierers ist der Beginn der Diagnose, nicht ihr Ergebnis. Die Kombination aus Wartebeziehungen, korrekter Ressourcenzuordnung und Transaktionsinformationen führt von „Die Tabelle ist blockiert“ zur tatsächlichen Ursache.

## Microsoft-Learn-Dokumentation

- [Understand and resolve blocking](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/performance/understand-resolve-blocking)
- [sys.dm_exec_requests](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-requests-transact-sql?view=sql-server-ver16)
- [sys.dm_tran_locks](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-tran-locks-transact-sql?view=sql-server-ver16)
- [sys.dm_exec_input_buffer](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-input-buffer-transact-sql?view=sql-server-ver16)
- [sys.dm_tran_session_transactions](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-tran-session-transactions-transact-sql?view=sql-server-ver16)
- [sys.dm_tran_database_transactions](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-tran-database-transactions-transact-sql?view=sql-server-ver16)
- [Blocked process threshold](https://learn.microsoft.com/en-us/sql/database-engine/configure-windows/blocked-process-threshold-server-configuration-option?view=sql-server-ver16)
- [KILL](https://learn.microsoft.com/en-us/sql/t-sql/language-elements/kill-transact-sql?view=sql-server-ver16)
