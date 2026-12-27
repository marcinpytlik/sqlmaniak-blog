---
title: "SPIDs von 0 bis 50 in SQL Server – wirklich eine Systemsitzung?"
date: 2026-12-27T19:35:00+01:00
draft: true
translationKey: "sql-server-spid-0-50"
slug: "sql-server-spid-0-bis-50"
description: "Wie man eine Systemsitzung erkennt, SPID 26 diagnostiziert und blocking_session_id in SQL Server 2022 richtig interpretiert."
categories: ["SQL Server"]
tags: ["SQL Server 2022", "SPID", "DMV", "Blocking", "Wait Statistics", "Fehleranalyse", "DBA"]
---

## SPID 26. Was macht diese Sitzung eigentlich?

Stellen wir uns eine Performance-Störung vor. Der Administrator öffnet ein Diagnosefenster und entdeckt SPID 26 in der Liste der Wartevorgänge.

Die erste Reaktion: Das ist doch eine Systemsitzung. Nummern bis 50 seien für SQL Server reserviert, Benutzersitzungen begännen bei 51.

Das ist eine verbreitete Faustregel, reicht aber für die Diagnose moderner SQL-Server-Versionen nicht aus. Interne Sitzungen können ebenfalls Kennungen größer als 50 haben.

Anstatt anhand der Nummer zu raten, prüfen wir, was die Datenbank-Engine über die Sitzung weiß.

## 1. SPID, session_id, request_id und Task

SPID ist die historische Bezeichnung für eine SQL-Server-Sitzungskennung. Moderne DMVs zeigen sie in der Spalte `session_id` an. Ein SPID ist weder eine Windows-Prozesskennung noch eine Thread- oder Transaktionskennung.

```sql
SELECT @@SPID AS CurrentSessionId;
```

Wichtige Unterscheidungen:

| Begriff | Was er identifiziert |
|---|---|
| `session_id` | Eine Sitzung der Datenbank-Engine |
| `request_id` | Einen konkreten Request innerhalb einer Sitzung |
| Task / Worker | Eine Arbeitseinheit / Ausführungsressource der Engine |
| `transaction_id` | Eine Transaktion |

Eine Sitzung kann ohne aktiven Request existieren, und ein einzelner Request kann mehrere Tasks umfassen, beispielsweise bei paralleler Ausführung. Eine Sitzungsnummer kann nach dem Ende der vorherigen Sitzung auch einer anderen Verbindung zugewiesen werden. Deshalb erfasse ich in einem Störungsbericht nicht nur den SPID, sondern auch Zeit, Instanz und `login_time`.

## 2. Warum reicht der Bereich 0–50 nicht aus?

Beim Start einer SQL-Server-Instanz werden interne Sitzungen und Hintergrundtasks erzeugt, die für den Betrieb der Engine benötigt werden. Dazu gehören unter anderem Arbeiten für Checkpoints, das Schreiben des Transaktionslogs, Speicherverwaltung, Deadlock-Erkennung und Datenbank-Recovery.

Ich würde jedoch keine Zuordnung wie „SPID 26 = immer Log Writer“ erstellen. Es gibt keine universelle, dokumentierte Zuordnung aller Nummern von 0 bis 50, die unabhängig von Version und Konfiguration gilt.

In SQL Server 2022 ist `sys.dm_exec_sessions.is_user_process` das richtige Kriterium:

- `0` – Systemsitzung;
- `1` – Benutzersitzung (einschließlich Verbindungen einer Anwendung, eines Dienstkontos oder Jobs).

Prüfen wir beide Gruppen auf unserer eigenen Instanz.

```sql
SELECT s.session_id,
       s.is_user_process,
       s.status,
       s.login_name,
       s.login_time,
       r.request_id,
       r.status AS request_status,
       r.command,
       r.wait_type
FROM sys.dm_exec_sessions AS s
LEFT JOIN sys.dm_exec_requests AS r
    ON r.session_id = s.session_id
WHERE s.is_user_process = 0
   OR s.session_id BETWEEN 0 AND 50
ORDER BY s.is_user_process, s.session_id, r.request_id;
```

Die Abfrage liefert die beobachteten Sitzungen mit Nummern von 0 bis 50 sowie alle sichtbaren Systemsitzungen, einschließlich solcher mit höheren Kennungen. Sie garantiert nicht für jede Nummer eine Ergebniszeile. Ebenso ist nicht garantiert, dass jede Instanz eine Systemsitzung oberhalb von 50 anzeigt.

Auch ein schneller Test der alten Faustregel ist hilfreich:

```sql
SELECT
    s.is_user_process,
    CASE WHEN s.session_id <= 50
         THEN '0-50' ELSE '>50' END AS SessionIdRange,
    COUNT_BIG(*) AS SessionCount
FROM sys.dm_exec_sessions AS s
GROUP BY s.is_user_process,
         CASE WHEN s.session_id <= 50
              THEN '0-50' ELSE '>50' END;
```

Es lohnt sich, diesen Test auf verschiedenen Instanzen nach dem Start und unter normaler Last durchzuführen. Das Ergebnis setze ich nicht voraus.

### DBA-Spickzettel: typische Systemtasks und ihre Aufgaben

Im Bericht suchen wir die tatsächlich ausgeführte Operation in `command` und den Kontext des Wartens. Das folgende Glossar beschreibt Mechanismen, die in Hintergrundprozessen und Tasks auftreten können. Die Funktionsnamen beziehen sich auf Mechanismen der Engine, nicht auf garantierte `command`-Werte oder feste SPIDs.

| Task / Funktion der Engine | Aufgabe | Beispiel für ein Diagnosesignal |
|---|---|---|
| Log Writer | Schreibt Transaktionslog-Einträge gemäß WAL auf den Datenträger | `LOGMGR_QUEUE` – Warten auf Arbeit; `WRITELOG` bei Requests, die auf einen Log-Flush warten |
| Checkpoint | Stößt das Schreiben geänderter Datenseiten an, um den Recovery-Aufwand zu begrenzen | `CHECKPOINT_QUEUE`; `SLEEP_BPOOL_FLUSH` bei I/O-Drosselung |
| Lazy Writer | Stellt verfügbare Speicherpuffer sicher, entfernt bei Bedarf gecachte Seiten und schreibt geänderte Seiten | `LAZYWRITER_SLEEP` |
| Ghost Cleanup | Entfernt als gelöscht markierte Datensätze physisch, sobald sie nicht mehr benötigt werden | `ghost_record_count` in `sys.dm_db_index_physical_stats` für das ausgewählte Objekt |
| Lock Monitor / Deadlock Monitor | Erkennt zyklische Blockierungen und bestimmt ein Deadlock-Opfer | `REQUEST_FOR_DEADLOCK_SEARCH` |
| Resource Monitor | Beobachtet den Ressourcenzustand, insbesondere Speicherdruck, und signalisiert Änderungen an die Engine | `sys.dm_os_process_memory`, `sys.dm_os_sys_memory` |
| Systemtasks auf Anforderung | Führen interne, von der Engine angeforderte Arbeiten aus | `ONDEMAND_TASK_QUEUE` |
| XE Dispatcher | Verarbeitet Extended-Events-Puffer und leitet Daten an asynchrone Ziele weiter | `XE_DISPATCHER_WAIT` |
| XE Timer | Betreut interne Zeitsteuerungsmechanismen von Extended Events | `XE_TIMER_EVENT` – interner Wait-Typ ohne eigenständige Interpretation |
| Service Broker Transmitter | Überträgt Service-Broker-Nachrichten über Transportverbindungen | `BROKER_TRANSMITTER` |
| Recovery / Redo | Spielt Log-Änderungen während der Wiederherstellung erneut ein; bei AG auch auf dem sekundären Replikat | Datenbankzustand, Error Log und bei AG Redo-Metriken |

Bei der Untersuchung von Ghost Records die physischen Indexstatistiken auf das betreffende Objekt begrenzen und den Scanmodus sorgfältig wählen; ein umfangreicher DETAILED-Scan kann teuer sein, und der Zähler kann im LIMITED-Modus fehlen.

Nicht jeder Mechanismus wird durch eine einzige Sitzung repräsentiert. Einige nutzen mehrere Tasks, andere laufen periodisch oder hängen von aktiven Funktionen der Instanz ab. Beispielsweise erfolgt bei einer AG Redo auf dem sekundären Replikat; diese Architektur darf nicht einem FCI allein zugeschrieben werden.

### Eine eigene SPID-0–50-Zuordnung generieren

Das folgende Skript liefert genau 51 Zeilen, je eine für jede Nummer von 0 bis 50. Es zeigt den sichtbaren Sitzungstyp, den ersten verfügbaren Request nach request_id, die Anzahl sichtbarer Requests sowie die tatsächlich beobachtete Operation und den Wait. Bei mehreren Requests nutzen wir die detailliertere Diagnose aus Abschnitt 3.

```sql
;WITH SessionNumbers AS
(
    SELECT CONVERT(smallint, 0) AS SessionId
    UNION ALL
    SELECT CONVERT(smallint, SessionId + 1)
    FROM SessionNumbers
    WHERE SessionId < 50
)
SELECT n.SessionId AS SPID,
       CASE
           WHEN s.session_id IS NULL THEN 'NOT VISIBLE'
           WHEN s.is_user_process = 0 THEN 'SYSTEM'
           WHEN s.is_user_process = 1 THEN 'USER'
           ELSE 'UNKNOWN'
       END AS SessionType,
       s.status AS SessionStatus,
       r.command AS ObservedCommand,
       r.wait_type AS ObservedWait,
       r.request_id AS SampleRequestId,
       COALESCE(r.VisibleRequestCount, 0) AS VisibleRequestCount,
       DB_NAME(r.database_id) AS RequestDatabase,
       s.login_time,
       @@SERVERNAME AS ServerName,
       SERVERPROPERTY('ProductVersion') AS ProductVersion,
       SYSDATETIMEOFFSET() AS CapturedAt
FROM SessionNumbers AS n
LEFT JOIN sys.dm_exec_sessions AS s
    ON s.session_id = n.SessionId
OUTER APPLY
(
    SELECT TOP (1)
           er.request_id, er.command, er.wait_type, er.database_id,
           COUNT_BIG(*) OVER () AS VisibleRequestCount
    FROM sys.dm_exec_requests AS er
    WHERE er.session_id = s.session_id
    ORDER BY er.request_id
) AS r
ORDER BY n.SessionId
OPTION (MAXRECURSION 100);
```

`NOT VISIBLE` bedeutet nur, dass zu diesem Zeitpunkt keine DMV-Zeile sichtbar ist. Es beweist nicht, dass die Nummer dauerhaft reserviert oder ungenutzt ist. Dies gilt auch für SPID 0. Das Ergebnis sollte zusammen mit Instanzversion und Messzeitpunkt gespeichert werden, statt es als allgemeingültige SQL-Server-Zuordnung zu behandeln.

Für eine Bestandsaufnahme aller sichtbaren Systemprozesse, einschließlich der SPIDs oberhalb von 50, verwenden wir die vorherige Abfrage mit `is_user_process = 0`. Erst beide Ansichten zusammen ergeben einen praktischen Spickzettel für die jeweilige Instanz.

## 3. SPID 26 – Diagnose Schritt für Schritt

Die folgenden Abfragen sind reine Leseabfragen für SQL Server 2022. Ersetze die angegebene Kennung durch die Sitzung, die du tatsächlich beobachtest. Für die vollständige Sicht auf die relevanten DMVs dieser SQL-Server-Version ist die Serverberechtigung `VIEW SERVER PERFORMANCE STATE` erforderlich.

**Zuerst die Sitzung:**

```sql
DECLARE @SessionId smallint = 26;

SELECT SYSDATETIMEOFFSET() AS captured_at,
       @@SERVERNAME AS server_name,
       s.session_id,
       s.is_user_process,
       s.login_time,
       s.login_name,
       s.host_name,
       s.program_name,
       s.status,
       s.open_transaction_count,
       s.last_request_start_time,
       s.last_request_end_time
FROM sys.dm_exec_sessions AS s
WHERE s.session_id = @SessionId;
```

Nun wissen wir, ob die Engine sie als Systemsitzung klassifiziert. Ein fehlendes Ergebnis kann bedeuten, dass die Sitzung beendet wurde oder die Diagnoseberechtigungen fehlen. Host- oder Anwendungsname sind kein unabhängiger Identitätsnachweis.

**Anschließend aktive Requests und SQL-Text:**

```sql
DECLARE @SessionId smallint = 26;

SELECT r.session_id,
       r.request_id,
       DB_NAME(r.database_id) AS database_name,
       r.status,
       r.command,
       r.wait_type,
       r.wait_time AS wait_ms,
       r.wait_resource,
       r.blocking_session_id,
       r.cpu_time AS cpu_ms,
       r.total_elapsed_time AS elapsed_ms,
       st.text AS batch_text
FROM sys.dm_exec_requests AS r
OUTER APPLY sys.dm_exec_sql_text(r.sql_handle) AS st
WHERE r.session_id = @SessionId
ORDER BY r.request_id;
```

`OUTER APPLY` erhält die Request-Zeile auch dann, wenn der Abfragetext nicht verfügbar ist. Ein interner Request muss keinen T-SQL-Text haben, den man einem Benutzer anzeigen kann. `batch_text` bezeichnet den verfügbaren Text des gesamten Batches, nicht zwingend der gerade ausgeführten einzelnen Anweisung.

Ein fehlender Request bedeutet weder, dass keine Sitzung existiert, noch dass keine offene Transaktion vorliegt.

**Zum Schluss prüfen, wer auf wen wartet:**

```sql
DECLARE @SessionId smallint = 26;

SELECT w.session_id AS waiting_session_id,
       w.exec_context_id,
       w.wait_type,
       w.wait_duration_ms,
       w.blocking_session_id,
       w.resource_description,
       b.is_user_process AS blocker_is_user_process
FROM sys.dm_os_waiting_tasks AS w
LEFT JOIN sys.dm_exec_sessions AS b
    ON b.session_id = w.blocking_session_id
WHERE w.session_id = @SessionId
   OR w.blocking_session_id = @SessionId
ORDER BY w.wait_duration_ms DESC;
```

Die Sicht zeigt wartende Tasks, keine Liste eindeutiger Sitzungen. Eine Sitzung kann in mehreren Zeilen erscheinen. Die erfassten Werte sind eine aktuelle Beobachtung, keine Historie des gesamten Vorfalls. Bei kurzzeitigen Problemen mehrere Stichproben erfassen und mit dem Zeitpunkt der Störungsmeldung korrelieren.

In Produktionsumgebungen sind auch die Diagnosedaten zu schützen: SQL-Text, Hostnamen und Anmeldungen können sensible Informationen enthalten.

## 4. SPID 0 in der Spalte blocking_session_id

Eine Sitzungsnummer ist von den Sonderwerten zu unterscheiden, die `sys.dm_exec_requests.blocking_session_id` zurückgibt. In SQL Server 2022:

| Wert | Bedeutung |
|---:|---|
| `0` oder `NULL` | Keine identifizierte blockierende Sitzung oder diese lässt sich nicht identifizieren |
| `-2` | Die Ressource gehört einer verwaisten verteilten Transaktion |
| `-3` | Die Ressource gehört einer Transaktion mit aufgeschobener Wiederherstellung |
| `-4` | Der Besitzer des blockierenden Latches ist derzeit nicht identifizierbar |
| `-5` | Der Besitzer wird bei diesem Latch-Typ nicht nachverfolgt; der Wert allein bedeutet keine Störung |
| positive Zahl | Kennung der als blockierend angegebenen Sitzung |

Wenn ich `blocking_session_id = 0` sehe, interpretiere ich das nicht als „eine Systemsitzung mit Nummer null blockiert meine Datenbank“. Ebenso ist `-2` keine normale Benutzersitzung, die wie eine gewöhnliche Verbindung beendet werden kann.

## 5. Was kann das Warten einer Systemsitzung bedeuten?

Interne Sitzungen verrichten für die Datenbank-Engine notwendige Arbeit. Beispielsweise stößt ein Checkpoint das Schreiben geänderter Datenseiten auf den Datenträger an, der Log Writer verarbeitet Schreibvorgänge für das Transaktionslog, und der Lock Monitor ist an der Deadlock-Erkennung beteiligt.

Ein langer Wartevorgang in einem Hintergrundprozess ist für sich genommen kein Nachweis eines Problems. Einige Tasks warten regelmäßig auf weitere Arbeit, andere auf das Ende asynchroner Operationen.

Wenn Benutzer tatsächlich betroffen sind, überprüfe ich die Ressource, auf die die Sitzung wartet, die Dauer und die Anzahl der betroffenen Requests. Ich korreliere dies mit Wait-Deltas, I/O-Latenzen, Recovery-Zustand der Datenbanken, dem Error Log und XE-Ereignissen.

Ich suche nicht nach einer Möglichkeit, die Systemsitzung zu entfernen. Ich suche nach der Ursache, weshalb die Arbeit der Engine nicht fortschreiten kann.

## 6. Sollten wir KILL verwenden?

Bei `is_user_process = 0` versuche ich nicht, die Sitzung mit `KILL` zu beenden. SQL Server erlaubt nicht, Systemprozesse auf diese Weise zu beenden.

Auch `is_user_process = 1` bedeutet nicht automatisch, dass das Beenden der Sitzung erlaubt oder sinnvoll ist. Zunächst müssen Identität, Verantwortlicher, Transaktion, Abhängigkeiten und Auswirkungen auf den Dienst geklärt sein.

Insbesondere in Umgebungen mit großen Datenbanken kann das Zurückrollen von Änderungen teuer und langwierig sein. Die Wiederverwendung einer SPID nach Ende der alten Sitzung birgt ein weiteres Risiko, wenn jemand den Befehl wiederholt, ohne die aktuelle Identität zu prüfen.

Wenn eine dafür freigegebene Benutzersitzung zuvor bewusst beendet wurde, lässt sich der Rollback-Fortschritt mit `KILL <session_id> WITH STATUSONLY` abfragen. Dieser Befehl beendet keine weitere Sitzung und stößt keinen Rollback an.

## Zusammenfassung

SPID 26 hat keine universelle Bedeutung. Eine SPID größer als 50 ist nicht automatisch eine Benutzerverbindung. Und null in der Spalte der blockierenden Sitzung ist etwas anderes als eine SPID-Nummer.

Für einen DBA ist die Nummer ein Ausgangspunkt. Zur Klassifizierung nutze ich `is_user_process`, zur Aktivitätsanalyse die Requests und zur Untersuchung der Warteursache die Tasks und Ressourcen.

Die wichtigste Regel:

> SQL Server nicht anhand einer Sitzungsnummer diagnostizieren. Die tatsächliche Arbeit der Engine diagnostizieren.

### Verwandte SQLManiak-Artikel

- [Wait Statistics – Wo beginnt die Performanceanalyse?](https://sqlmaniak.blog/de/posts/wait-statistics-sql-server/)
- [Blocking, Lock Waits und Timeouts](https://sqlmaniak.blog/de/posts/blocking-lock-waits-timeouts/)

### Dokumentation

- [Microsoft Learn – sys.dm_exec_sessions](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-sessions-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – sys.dm_exec_requests](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-requests-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – sys.dm_os_waiting_tasks](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-os-waiting-tasks-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – sp_who](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-who-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – KILL](https://learn.microsoft.com/en-us/sql/t-sql/language-elements/kill-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – Thread and task architecture guide](https://learn.microsoft.com/en-us/sql/relational-databases/thread-and-task-architecture-guide?view=sql-server-ver16)
- [Microsoft Learn – Understand and resolve SQL Server blocking problems](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/performance/understand-resolve-blocking)
- [Microsoft Learn – sys.dm_os_wait_stats](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-os-wait-stats-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – Ghost cleanup process guide](https://learn.microsoft.com/en-us/sql/relational-databases/ghost-record-cleanup-process-guide?view=sql-server-ver16)
- [Microsoft Learn – sys.dm_os_tasks](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-os-tasks-transact-sql?view=sql-server-ver16)
