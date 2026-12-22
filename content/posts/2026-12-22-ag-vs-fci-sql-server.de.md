---
title: "AG oder FCI — welche Probleme sie tatsächlich lösen und welche nicht"
date: 2026-12-22T08:00:00+01:00
slug: ag-oder-fci-sql-server
description: "Vergleich von Availability Groups und Failover Cluster Instances in SQL Server: Schutzumfang, Storage, Failover und typische Missverständnisse."
tags: [SQLServer, AlwaysOn, AvailabilityGroups, FCI, Hochverfügbarkeit]
categories: [SQL Server]
draft: false
---

Availability Groups und Failover Cluster Instances werden häufig unter dem Begriff „HA“ in einen Topf geworfen.

Beide Lösungen erhöhen die Verfügbarkeit, schützen das System jedoch auf unterschiedliche Weise.

## FCI

Eine Failover Cluster Instance schützt die SQL-Server-Instanz. In einer typischen Architektur nutzen mehrere Clusterknoten gemeinsam genutzten Storage.

Nach einem Failover startet der SQL-Server-Dienst auf einem anderen Knoten, und die Anwendung verwendet weiterhin den virtuellen Instanznamen.

## Availability Groups

Eine Availability Group arbeitet auf Datenbankebene. Jedes Replikat verfügt über eine eigene Kopie der Daten.

Der Listener stellt der Anwendung einen stabilen Verbindungsendpunkt zur Verfügung.

## Der wichtigste Unterschied

FCI:

- schützt die Instanz,
- erstellt keine zweite Datenkopie auf der Storage-Ebene von SQL Server,
- umfasst Objekte auf Instanzebene.

AG:

- schützt ausgewählte Datenbanken,
- hält separate Datenkopien vor,
- erfordert einen gesonderten Ansatz für Logins, Jobs und andere Objekte auf Instanzebene.

## Failover ist kein Backup

Weder AG noch FCI ersetzen Backups. HA und DR lösen andere Probleme als die Möglichkeit, Daten zu einem bestimmten Zeitpunkt wiederherzustellen.

## Was sollte man vor der Entscheidung prüfen?

- was genau geschützt werden soll,
- welche RTO- und RPO-Vorgaben gelten,
- ob eine zweite Datenkopie benötigt wird,
- ob gemeinsam genutzter Storage vorhanden ist,
- wie Logins und Jobs gehandhabt werden,
- ob ein schreibgeschütztes Replikat benötigt wird.

## Zusammenfassung

Die Frage „AG oder FCI?“ greift zu kurz.

Zunächst muss geklärt werden, vor welcher Art von Ausfall das System geschützt werden soll und welchen Umfang der Failover haben soll.