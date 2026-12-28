---
title: "12 Dinge, die ein DBA vor dem Jahreswechsel 2027 prüfen sollte"
date: 2026-12-29T08:00:00+01:00
slug: sql-server-dba-jahresend-checkliste
description: "SQL-Server-DBA-Checkliste zum Jahresende: Backup, Restore, CHECKDB, Jobs, Kapazität, Query Store, Sicherheit, HA und Dokumentation."
tags: [SQLServer, DBA, Checkliste, Monitoring, Wartung]
categories: [SQL Server]
draft: false
---

Das Jahresende ist ein guter Zeitpunkt, um mehr zu prüfen als nur, ob SQL Server läuft.

Wir sollten prüfen, ob wir auf den Moment vorbereitet sind, in dem er nicht mehr läuft.

## 1. Letzte Backups

```sql
SELECT
    database_name,
    type,
    MAX(backup_finish_date) AS LastBackup
FROM msdb.dbo.backupset
GROUP BY database_name, type
ORDER BY database_name, type;
```

## 2. Wiederherstellungstest

Ein grüner Status des Backup-Jobs ist kein Wiederherstellungstest. Führe eine tatsächliche Wiederherstellung durch und miss ihre Dauer.

## 3. DBCC CHECKDB

Überprüfe, ob CHECKDB für alle wichtigen Datenbanken ausgeführt wird und die Ergebnisse überwacht werden.

## 4. Fehlgeschlagene Jobs

Betrachte nicht nur den letzten Tag. Suche nach Mustern und wiederkehrenden Fehlern.

## 5. Deaktivierte Jobs

Prüfe, ob jeder deaktivierte Job bewusst deaktiviert wurde.

## 6. Freier Speicherplatz

Prüfe den freien Speicherplatz auf den Volumes, die Größe der Daten- und Protokolldateien sowie von TempDB und die Wachstumstrends.

## 7. Autogrowth

Autogrowth sollte eine Absicherung sein, kein alltäglicher Mechanismus zur Kapazitätsverwaltung.

## 8. Query Store

Prüfe Status, Größe, den Grund für den Read-only-Modus, erzwungene Pläne und bekannte Regressionen.

## 9. Sicherheit

Überprüfe Mitglieder von `sysadmin`, ungenutzte Logins, Dienstkonten und Rollen in kritischen Datenbanken.

## 10. HA/DR

Prüfe den Zustand von AGs, FCIs oder Log Shipping, das Monitoring und die Aktualität des Runbooks.

## 11. SQL Server Error Log und Warnmeldungen

Prüfe, ob zuvor als vorübergehend eingestufte Fehler erneut auftreten und ob Warnmeldungen die richtigen Personen erreichen.

## 12. Dokumentation

Überprüfe das Wiederherstellungsverfahren, Kontakte, Abhängigkeiten, Dienstkonten, Anwendungseinstiegspunkte und den Failover-Plan.

## Zusammenfassung

Es geht nicht um zwölf grüne Häkchen.

Es geht darum, bewusst zu bestätigen, dass das System überwacht wird, wiederherstellbar ist und verstanden wird.

Ein gelassener DBA beendet das Jahr mit Wissen, nicht mit Hoffnung.