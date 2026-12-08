---
title: "SQL Agent: Runbook für Warnungen und Auftragsverlauf — aufbewahren, bereinigen, überwachen"
date: "2025-10-04"
slug: "sql-agent-warnungen-auftragsverlauf-runbook"
draft: false
description: "Ein kompakter Praxisleitfaden: Auftragsverlauf länger aufbewahren, automatisch bereinigen sowie Warnungen und Operatoren ohne GUI-Klicks einrichten."
tags: ["SQL Server", "SQL Agent", "Runbook", "Überwachung", "DBA"]
author: "Marcin Pytlik | SQLManiak"
banner: "/images/sql-agent-runbook-historia-alerty.png"
canonical: "https://sqlmaniak.blog/sql-agent-runbook-historia-alerty"
---

Einleitung
----------
Verschwindet der Auftragsverlauf? Werden bei Warnungen keine Benachrichtigungen verschickt? Mit den folgenden Skripten lassen sich die Einstellungen einmalig vornehmen — und danach schläft man etwas ruhiger.

## Mehr Auftragsverlauf aufbewahren
```sql
EXEC msdb.dbo.sp_set_sqlagent_properties
  @jobhistory_max_rows = 200000,
  @jobhistory_max_rows_per_job = 5000;
```

## Alte Verlaufseinträge regelmäßig bereinigen
```sql
-- Raz dziennie wyczyść „szum” starszy niż 30 dni
EXEC msdb.dbo.sp_purge_jobhistory @oldest_date = DATEADD(day,-30,GETDATE());
```

## Operator und kritische Warnung (Schweregrad 20–25)
```sql
EXEC msdb.dbo.sp_add_operator @name = N'DBA-OnCall', @email_address = N'dba@contoso.local';

EXEC msdb.dbo.sp_add_alert
  @name=N'Błędy krytyczne (20-25)',
  @message_id=0, @severity=0, @include_event_description_in=1,
  @notification_message=N'Krytyczny błąd na serwerze', @delay_between_responses=600,
  @job_id=NULL, @database_name=N'',
  @event_description_keyword=N'Error: 2[0-5]',
  @performance_condition=NULL, @wmi_namespace=NULL, @wmi_query=NULL,
  @has_notification=1;
EXEC msdb.dbo.sp_add_notification @alert_name=N'Błędy krytyczne (20-25)', @operator_name=N'DBA-OnCall', @notification_method=1;
```

## Zustand des SQL Agents überwachen
- Läuft `SQLSERVERAGENT`?  
- Hängt ein Auftrag scheinbar fest oder läuft ungewöhnlich lange?  
- Eine Warnung auslösen, wenn seit X Stunden keine „Successful job runs“ mehr vorliegen.

> Ergänze ein Grafana-Dashboard mit erfolgreichen und fehlgeschlagenen Aufträgen pro Stunde sowie der längsten Auftragslaufzeit.
