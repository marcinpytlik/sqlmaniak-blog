---
title: "SQL-Server-Dienstkonten — Domänenkonten, gMSA und minimale Berechtigungen"
date: 2026-12-15T08:00:00+01:00
slug: sql-server-dienstkonten-gmsa
description: "Wie man SQL-Server-Dienstkonten, die Trennung von Engine und Agent, gMSA, SPNs und das Prinzip der geringsten Rechte gestaltet."
tags: [SQLServer, Sicherheit, gMSA, Dienstkonten, DBA]
categories: [SQL Server]
draft: false
---

Ein SQL-Server-Dienstkonto ist mehr als nur ein Eintrag in `services.msc`.

Es beeinflusst die Authentifizierung, den Zugriff auf Netzwerkressourcen, SPNs und die Sicherheit der gesamten Instanz.

## Engine und Agent trennen

Verwende nach Möglichkeit getrennte Konten für die SQL Server Database Engine und den SQL Server Agent.

## Warum gMSA?

Ein Group Managed Service Account ermöglicht die Verwendung eines Domänenkontos, ohne dessen Kennwort manuell verwalten zu müssen.

Das reduziert Probleme mit ablaufenden Kennwörtern, manueller Rotation und der Speicherung von Kennwörtern in der Dokumentation.

## Dienstkonto prüfen

```sql
SELECT
    servicename,
    service_account,
    startup_type_desc,
    status_desc
FROM sys.dm_server_services;
```

## Zugriff auf Netzwerkfreigaben

Wenn SQL Server Sicherungen auf eine UNC-Freigabe schreibt, muss das Dienstkonto der Database Engine Zugriff auf diese Freigabe haben.

## SQL Server Agent und Proxy

Für PowerShell, CmdExec oder SSIS lassen sich Credential und Proxy verwenden, um die Berechtigungen einer bestimmten Aufgabe zu begrenzen.

## SPN

Bei Kerberos-Authentifizierung sollte der SPN des SQL-Server-Dienstes geprüft werden. Ein falscher oder doppelter SPN kann zum Rückfall auf NTLM oder zu Authentifizierungsproblemen führen.

## Minimale Berechtigungen

Ein Dienstkonto sollte ohne entsprechende Begründung weder Domain Admin noch lokaler Administrator sein.

## Fazit

gMSA vereinfacht die Kennwortverwaltung. Berechtigungen, SPNs, Netzwerkzugriff und die Trennung der Verantwortlichkeiten müssen dennoch sorgfältig gestaltet werden.