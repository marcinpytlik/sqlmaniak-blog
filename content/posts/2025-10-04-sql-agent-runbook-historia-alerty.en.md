---
title: "SQL Agent: an alert and job history runbook — retain, purge, monitor"
date: "2025-10-04"
slug: "sql-agent-alerts-job-history-runbook"
draft: false
description: "A concise, practical guide to retaining job history longer, purging it automatically, and configuring alerts and operators without clicking through the UI."
tags: ["SQL Server", "SQL Agent", "Runbook", "Monitoring", "DBA"]
author: "Marcin Pytlik | SQLManiak"
banner: "/images/sql-agent-runbook-historia-alerty.png"
canonical: "https://sqlmaniak.blog/sql-agent-runbook-historia-alerty"
---

Introduction
------------
Is your job history disappearing? Are your alerts failing to notify anyone? The scripts below help you configure these settings once and sleep a little easier.

## Retain more job history
```sql
EXEC msdb.dbo.sp_set_sqlagent_properties
  @jobhistory_max_rows = 200000,
  @jobhistory_max_rows_per_job = 5000;
```

## Purge old history regularly
```sql
-- Raz dziennie wyczyść „szum” starszy niż 30 dni
EXEC msdb.dbo.sp_purge_jobhistory @oldest_date = DATEADD(day,-30,GETDATE());
```

## Operator and critical alert (severity 20–25)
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

## Monitor SQL Agent health
- Is `SQLSERVERAGENT` running?  
- Is a job apparently stuck or running much longer than expected?  
- Trigger an alert if there have been no “Successful job runs” for X hours.

> Add a Grafana dashboard showing job successes and failures per hour and the longest job execution time.
