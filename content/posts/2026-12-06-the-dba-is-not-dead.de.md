---
title: "Der DBA ist nicht tot. Die traditionelle DBA-Rolle ist es."
date: 2026-12-06T08:00:00+01:00
draft: false
translationKey: "the-dba-is-not-dead"
description: "Die Zukunft des DBA-Berufs im KI-Zeitalter: Produktionserfahrung, Automatisierung, Architektur, Verantwortung und Ausbildung zukünftiger Administratoren."
categories: ["Datenbankadministration", "SQL Server"]
tags: ["DBA", "KI", "Automatisierung", "Datenbankarchitektur", "Karriere", "SQL Server"]
---

*Der Datenbankadministrator ist nicht tot. Die traditionelle Rolle verändert sich.*

## 1. Erleben wir das Ende des DBA-Berufs?

Am 24. November 2026 erschien bei MSSQLTips der Artikel [Is the DBA dead?](https://www.mssqltips.com/sqlservertip/11782/is-the-dba-dead/) von Daniel Calbimonte.

Ich habe ihn mit großem Interesse gelesen, denn er betrifft einen Beruf, mit dem ich seit vielen Jahren verbunden bin. Zu diesem Beitrag haben mich nicht nur diese Veröffentlichung, sondern auch Gespräche mit meinem Kollegen Arek inspiriert, in denen wir immer wieder über die Zukunft des DBA-Berufs, die Entwicklung künstlicher Intelligenz und die sich verändernde Rolle von Datenbankadministratoren diskutiert haben.

Deshalb möchte ich meine eigenen Überlegungen, Beobachtungen und Erfahrungen aus vielen Jahren beruflicher Tätigkeit und Lehre teilen.

Als SQL-Server-Administrator, Architekt, Microsoft Certified Trainer seit 2005 und Hochschuldozent konnte ich mehrere Generationen von Datenbanktechnologien miterleben.

Ich habe gesehen, wie sich Betriebssysteme, Prozessorarchitekturen, Speichersubsysteme, Administrationswerkzeuge, Programmiersprachen und Ansätze zur Anwendungsentwicklung verändert haben. Ich habe die Entwicklung von Virtualisierung, Hochverfügbarkeitslösungen, Cloud Computing, Automatisierung und DevOps beobachtet.

Heute beobachte ich einen weiteren Wandel: die Entwicklung künstlicher Intelligenz.

Jedes Mal stellte sich eine ähnliche Frage: **Werden Datenbankadministratoren noch gebraucht?**

Meiner Meinung nach stellen wir auch diesmal die falsche Frage. Wir sollten nicht fragen, ob der DBA-Beruf überlebt, sondern wie er in fünf oder zehn Jahren aussehen wird.

## 2. Wir sollten schon früher überflüssig werden

Künstliche Intelligenz ist nicht die erste Technologie, die die Arbeitsweise von Administratoren verändert.

| Technologie | Auswirkungen auf die DBA-Arbeit |
|---|---|
| Grafische Administrationswerkzeuge | Vereinfachung alltäglicher Vorgänge |
| Virtualisierung | Unabhängigkeit von Teilen der physischen Infrastruktur |
| PowerShell | Automatisierung wiederkehrender Aufgaben |
| Cloud Computing | Übertragung eines Teils der Verantwortung an den Dienstanbieter |
| DevOps | Integration von Administration und Softwareentwicklung |
| Infrastructure as Code | Deklarative Verwaltung der Infrastruktur |
| Künstliche Intelligenz | Automatisierung von Teilen der Analyse, Diagnose und Lösungsentwicklung |
| KI-Agenten | Möglichkeit, mehrstufige Aufgaben autonom auszuführen |

Jede dieser Technologien verringerte den Bedarf an bestimmten manuellen Tätigkeiten. Gleichzeitig entstanden neue Probleme, Aufgaben und Verantwortungsbereiche.

Virtualisierung hat Administratoren nicht abgeschafft. Die Cloud hat Administratoren nicht abgeschafft. Auch die Automatisierung hat sie nicht abgeschafft.

Verändert haben sich die Fähigkeiten, die Menschen in diesem Beruf benötigen. Ich glaube, dass künstliche Intelligenz diesen Prozess beschleunigen wird, auch wenn das Ausmaß der Veränderungen größer sein könnte als bei früheren Technologien.

## 3. Vom Serveradministrator zum Data Platform Engineer

Im traditionellen Arbeitsmodell war ein SQL-Server-Administrator vor allem für die Installation und Konfiguration von Instanzen, Backups, Datenbankwiederherstellungen, die Verwaltung von Indizes und Statistiken, die Leistungsüberwachung, Berechtigungen, Updates und die Behebung von Produktionsproblemen verantwortlich.

Alle diese Aufgaben bleiben wichtig. Immer mehr davon lassen sich jedoch automatisieren, und einige können vom Anbieter eines verwalteten Datenbankdienstes übernommen werden.

Heutige Administratoren müssen zunehmend Anwendungsarchitektur, ORM-Mechanismen, Authentifizierungsprotokolle, verteilte Systeme, Containerisierung, CI/CD-Prozesse und die Sicherheit der gesamten Umgebung verstehen.

SQL Server zu kennen reicht nicht mehr aus. Wir müssen seine Rolle im gesamten IT-Ökosystem der Organisation verstehen.

| Modell | Hauptverantwortungsbereich |
|---|---|
| Traditional DBA | Administration von Instanzen und Datenbanken |
| Automation DBA | Automatisierung administrativer Prozesse |
| Database Reliability Engineer | Zuverlässigkeit und Observability der Datenplattform |
| Database Platform Engineer | Aufbau und Betrieb von Datenbankplattformen |
| Database Architect | Entwurf von Architektur und Datenstrategie |
| AI-Augmented Database Engineer | Einsatz von KI bei Verwaltung, Diagnose und Entwurf |

Dies ist weder eine formale Klassifizierung von Stellen noch ein verbindlicher Karrierepfad. Es ist meine Art, die Veränderungen darzustellen, die ich in der Branche beobachte.

## 4. KI kann ein Skript schreiben. Weiß sie auch, wann man es nicht ausführen sollte?

Ein T-SQL-Skript zu generieren ist keine große Herausforderung mehr. Man muss ein KI-Modell nur bitten, ein Skript zum Neuaufbau von Indizes in einer Datenbank vorzubereiten.

Eine mögliche Antwort lautet:

```sql
ALTER INDEX ALL
ON dbo.LargeTable
REBUILD;
```

Eine technisch gültige Anweisung. Aber ist sie angemessen?

Stellen wir uns eine produktive SQL-Server-Umgebung vor, in der eine einzelne Datenbank 40 TB groß ist.

Haben wir vor der Ausführung einer solchen Anweisung geprüft:

- die Größe der Indizes und einzelnen Partitionen,
- den verfügbaren Platz im Transaktionsprotokoll,
- den Durchsatz des Speichersubsystems,
- die Auswirkungen des Vorgangs auf aktive Transaktionen,
- die Verfügbarkeit von TempDB,
- das Wartungsfenster,
- die Auswirkungen auf Replikation oder Hochverfügbarkeitsmechanismen,
- die Folgen eines Abbruchs des Vorgangs,
- die tatsächliche Notwendigkeit des Index-Neuaufbaus?

Ist der Neuaufbau eines Index überhaupt eine Lösung für das Problem, das wir lösen möchten?

In den Umgebungen, mit denen ich arbeite, haben wir es mit Dutzenden Terabyte Daten, Milliarden von Datensätzen und Tausenden von Indizes zu tun. In dieser Größenordnung ist syntaktische Korrektheit nur ein kleiner Teil des Problems.

Ein KI-Modell kann helfen, all diese Aspekte zu analysieren, wenn wir den passenden Kontext, Messwerte und Rahmenbedingungen bereitstellen. Das bedeutet nicht, dass es automatisch vollständige Kenntnisse der Produktionsumgebung erlangt.

**Der Wert eines erfahrenen Administrators liegt nicht nur darin, eine Anweisung schreiben zu können, sondern auch darin, entscheiden zu können, ob sie ausgeführt werden sollte.**

## 5. Ein Backup ist keine Disaster-Recovery-Strategie

KI kann ohne große Schwierigkeiten die folgende Anweisung vorbereiten:

```sql
BACKUP DATABASE [ProductionDB]
TO DISK = N'X:\Backup\ProductionDB.bak'
WITH COMPRESSION, CHECKSUM, STATS = 5;
```

Sie kann auch einen Backup-Zeitplan, ein Skript zur Datenbankwiederherstellung oder eine Lösung zur Überwachung erfolgreicher Backups generieren.

Eine Disaster-Recovery-Strategie endet jedoch nicht mit der Ausführung einer BACKUP-Anweisung. Das ist erst der Anfang.

| Bereich | Frage, die wir beantworten müssen |
|---|---|
| RPO | Wie viele Daten darf die Organisation verlieren? |
| RTO | Wie lange darf das System nicht verfügbar sein? |
| Recovery | Wie lange dauert die tatsächliche Datenbankwiederherstellung? |
| Sicherheit | Sind Backups vor unberechtigtem Zugriff und Ransomware geschützt? |
| Abhängigkeiten | Funktionieren Anwendungen und Integrationen nach der Datenbankwiederherstellung? |
| Tests | Wann wurde zuletzt ein vollständiger Wiederherstellungstest durchgeführt? |
| Business Continuity | In welcher Reihenfolge sollten die Systeme wiederhergestellt werden? |

Bei Datenbanken mit mehreren Terabyte kann die Wiederherstellungsdauer einer der wichtigsten Entwurfsparameter sein.

Mich interessiert nicht allein die Information, dass ein Backup mit dem Status SUCCESS abgeschlossen wurde. Mich interessiert, ob der Betrieb der Organisation innerhalb der geforderten Zeit wiederhergestellt werden kann.

KI kann bei der Vorbereitung und Durchführung von Wiederherstellungstests helfen. Sie kann die Ergebnisse analysieren und Schwachstellen erkennen. Die Organisation muss jedoch das akzeptable Risiko bestimmen, geeignete Ressourcen bereitstellen und die Wirksamkeit der gesamten Strategie überprüfen.

**Backup ist ein technischer Vorgang. Disaster Recovery ist die Fähigkeit einer Organisation, den Betrieb ihrer Systeme wiederherzustellen.**

## 6. Database High Availability bedeutet nicht Application High Availability

Wir können eine ordnungsgemäß funktionierende Failover Cluster Instance aufbauen, Availability Groups, redundante Netzwerkverbindungen und eine geeignete Speicherinfrastruktur konfigurieren. Wir können einen erfolgreichen Failover durchführen.

SQL Server wird verfügbar sein. Aber wird auch die Anwendung verfügbar sein?

Was geschieht mit aktiven Verbindungen während eines Failovers? Verfügt die Anwendung über eine geeignete Retry-Strategie? Könnte die Wiederholung der Transaktion dazu führen, dass ein Geschäftsvorgang zweimal ausgeführt wird?

Wie verhält sich der Verbindungspool? Sind Anwendungsabhängigkeiten, DNS und Authentifizierungsinfrastruktur auf einen Ausfall vorbereitet? Behandelt eine Anwendung mit Entity Framework Core vorübergehende Fehler korrekt?

Deshalb interessieren mich Themen an der Schnittstelle zwischen Administration, Architektur und Programmierung. Ein Administrator, der nur die Mechanismen von SQL Server versteht, sieht lediglich einen Teil des Gesamtsystems.

**SQL Server kann hochverfügbar sein, während die Anwendung es nicht ist.**

Ich sehe die Zukunft des DBA-Berufs unter anderem in der Fähigkeit, die Systemverfügbarkeit aus der Perspektive des gesamten Geschäftsdienstes zu betrachten.

## 7. KI als Werkzeug des Engineers

Ich bin kein Gegner künstlicher Intelligenz. Ganz im Gegenteil.

Ich nutze sie sowohl bei datenbankbezogenen Tätigkeiten als auch bei Softwareentwicklung, Dokumentation, Tests und Architekturentwurf.

Ich sehe einen enormen Nutzen von KI bei der Analyse von Abfrageausführungsplänen, der Interpretation von Wait Statistics, der Analyse von Query-Store-Daten, der Generierung von Diagnoseskripten, der Erstellung von Regressionstests, der Quellcodeanalyse, der Vorbereitung von Ausfallszenarien, der Erstellung technischer Dokumentation, der Analyse von Sicherheitskonfigurationen und dem Entwurf alternativer Architekturlösungen.

Der Einsatz von KI sollte jedoch nicht bedeuten, ihre Antworten bedingungslos zu akzeptieren.

In der technischen Arbeit brauchen wir weiterhin Hypothesen, Experimente, Messungen, Ergebnisanalysen und die Möglichkeit, Tests zu wiederholen.

Generierter Code ist kein Beweis für Korrektheit. Eine generierte Empfehlung ist kein Beweis für ihre Wirksamkeit. Generierte Dokumentation ist kein Beweis dafür, dass der beschriebene Mechanismus tatsächlich funktioniert.

**KI kann den Engineering-Prozess beschleunigen, sollte aber den Verifikationsprozess nicht ersetzen.**

## 8. Vom Administrator, der KI nutzt, zum Administrator, der KI verwaltet

Heute nutzen viele Menschen künstliche Intelligenz als Dialogwerkzeug. Wir stellen Fragen, generieren Code und analysieren Ergebnisse.

Die nächste Stufe sind KI-Agenten, die Werkzeuge nutzen, Abfragen ausführen, Telemetriedaten analysieren und im Rahmen festgelegter Berechtigungen Aktionen durchführen können.

Ich stelle mir eine Umgebung vor, in der ein KI-Agent:

1. Eine Verschlechterung der Abfrageleistung erkennt.
2. Daten aus Query Store abruft.
3. Historische Ausführungspläne vergleicht.
4. Wait Statistics analysiert.
5. Eine Hypothese zur Problemursache erstellt.
6. Eine Lösung vorschlägt.
7. Diese in einer Testumgebung überprüft.
8. Ergebnisse und potenzielle Risiken präsentiert.
9. Die Empfehlung einem Administrator zur Genehmigung vorlegt.

Müssen alle diese Vorgänge manuell von einem Menschen durchgeführt werden? Nein.

Sollte der Agent uneingeschränkten Zugriff auf die Produktionsumgebung haben? Ebenfalls nein.

Dieses Modell bringt neue Verantwortungsbereiche mit sich: Least Privilege, Separation of Duties, Human-in-the-loop, Auditierung von Vorgängen, Schutz der an Modelle übermittelten Daten, Kostenkontrolle, Begrenzung des Änderungsumfangs, Verwaltung von Agentenidentitäten und Schutz vor Prompt Injection.

Meiner Meinung nach könnte die Verwaltung von KI-Agenten, die innerhalb von Datenplattformen arbeiten, eine zukünftige Spezialisierung von Administratoren werden. Jemand muss Kontrollen entwerfen, die Automatisierung ermöglichen, ohne unannehmbare Risiken einzugehen.

## 9. Die Cloud beseitigt die Verantwortung nicht

Dienste wie Azure SQL Database verändern den Verantwortungsumfang eines Administrators. Der Anbieter kann die Verantwortung für Hardware, Systemupdates, bestimmte Wartungsvorgänge, automatische Backups und Hochverfügbarkeitsmechanismen übernehmen.

Datenmodellentwurf, Abfrageoptimierung, logische Sicherheit, Kostenmanagement, Datenklassifizierung, Anwendungsintegration, Datenlebenszyklus, Einhaltung regulatorischer Anforderungen und Wiederherstellungsstrategie benötigen jedoch weiterhin Aufmerksamkeit.

Eine Datenbank in die Cloud zu verlagern löst nicht automatisch alle Probleme.

Eine schlecht entworfene Abfrage bleibt eine schlecht entworfene Abfrage. Eine ineffiziente Anwendung bleibt ineffizient. Falsch konfigurierte Berechtigungen bleiben ein Risiko.

Was sich ändert, ist das Modell der geteilten Verantwortung. Statt eines physischen Servers verwalten wir zunehmend einen Dienst, seine Konfiguration, sein Verhalten und seine Kosten.

## 10. Was sagt der Arbeitsmarkt tatsächlich?

Der Artikel von Daniel Calbimonte verweist auf Prognosen des U.S. Bureau of Labor Statistics.

Dabei sollte man das Beschäftigungswachstum über den gesamten Prognosezeitraum vom jährlichen Wachstum unterscheiden. In der BLS-Prognose für 2025–2035 wird für Datenbankadministratoren und Datenbankarchitekten zusammen ein Beschäftigungswachstum von etwa 4 % über das Jahrzehnt erwartet, nicht von 4 % pro Jahr.

| Berufsgruppe | Prognostizierte Beschäftigungsänderung 2025–2035 |
|---|---:|
| Database Administrators | Etwa 0 % |
| Database Architects | Etwa +9 % |
| Database Administrators and Architects | Etwa +4 % |

Diese Daten betreffen den US-amerikanischen Arbeitsmarkt. Sie lassen sich nicht unmittelbar auf Polen übertragen und sind keine Garantie für die zukünftige Beschäftigung. Sie belegen auch nicht, dass KI die direkte Ursache der beobachteten Veränderungen ist.

Sie weisen jedoch auf eine interessante Entwicklung hin: Die prognostizierte Nachfrage nach Architekturkompetenzen wächst schneller als die Nachfrage nach traditioneller Datenbankadministration.

Quelle: [U.S. Bureau of Labor Statistics – Database Administrators and Architects](https://www.bls.gov/ooh/computer-and-information-technology/database-administrators.htm).

## 11. Die größte Gefahr, über die zu wenig gesprochen wird

Als Dozent und Trainer sehe ich ein weiteres Problem. Was geschieht mit der Entwicklung von Junior-Administratoren?

Im traditionellen Modell begann ein Junior DBA mit einfachen Aufgaben. Er lernte, Backups durchzuführen, Datenbanken wiederherzustellen, Berechtigungen zu konfigurieren, Protokolle zu analysieren, Skripte zu erstellen und grundlegende Probleme zu diagnostizieren.

Nach und nach sammelte er Erfahrung. Er machte Fehler in Laborumgebungen. Er beobachtete das Verhalten von Systemen. Mit der Zeit begann er zu verstehen, warum die einzelnen Mechanismen so funktionieren, wie sie funktionieren.

Heute kann künstliche Intelligenz viele dieser Tätigkeiten für ihn übernehmen.

Und genau hier entsteht ein Paradox.

**Wenn KI die Aufgaben eines Junior DBA übernimmt, wie sollen zukünftige Administratoren die Erfahrung sammeln, die sie für die Arbeit auf Senior-DBA-Niveau benötigen?**

Wer wird in zehn Jahren die von künstlicher Intelligenz generierten Empfehlungen überprüfen?

Wir können nicht erwarten, dass erfahrene Spezialisten entstehen, ohne den Prozess des Erfahrungserwerbs zu durchlaufen.

Deshalb glaube ich, dass wir auch unsere Lehrmethoden ändern müssen. Wir sollten Studierenden den Einsatz von KI nicht verbieten. Wir sollten ihnen beibringen:

- die richtigen Fragen zu stellen,
- interne Mechanismen zu verstehen,
- Antworten kritisch zu analysieren,
- Experimente vorzubereiten,
- Leistung zu messen,
- Hypothesen zu überprüfen,
- falsche Annahmen zu erkennen,
- die Folgen von Änderungen vorherzusehen.

Es genügt nicht, dass Studierende ein funktionierendes Skript generieren können. Sie sollten auch erklären können, warum es funktioniert, wann es nicht mehr funktioniert und welche Nebenwirkungen es haben kann.

**Wir müssen das Verständnis von Technologie vermitteln, nicht nur deren Bedienung.**

## 12. Wie bereite ich mich selbst auf die Zukunft vor?

In den letzten Jahren habe ich mich zunehmend über die traditionellen Aufgaben eines SQL-Server-Administrators hinaus entwickelt. Ich entwickle eigene Projekte, die verschiedene IT-Bereiche miteinander verbinden.

| Projekt | Entwicklungsbereich |
|---|---|
| SQLManiak.SemanticSearch | Embeddings, semantische Suche, hybride Suche, lokale KI-Modelle |
| SQLManiak.DBAMonitor | Automatisierung, Monitoring, Diagnose und Observability |
| SQLManiak.ChatArchive | Datenarchitektur, Archivierung, REST API und API Gateway |
| SQLManiak.SecretStore | Security Engineering, DPAPI, Zugriffskontrolle |
| InvoiceOps | .NET, Entity Framework Core, Systementwurf und Integrationen |
| EF Core aus Sicht eines DBA | Zusammenarbeit zwischen Anwendungs- und Datenbankwelt |
| Inside Kerberos | Authentifizierung, Delegation und Sicherheitsarchitektur |

Ich führe diese Projekte nicht an, weil jeder Administrator Programmierer, KI-Spezialist oder Cybersicherheitsexperte werden muss. Ich führe sie an, weil sie meine eigene Entwicklungsrichtung veranschaulichen.

SQL Server bleibt die Grundlage meiner beruflichen Arbeit. Ich erweitere meine Kompetenzen um Technologien, mit denen ich das Umfeld der Datenbankplattform besser verstehen kann.

Ich versuche nicht, mit künstlicher Intelligenz um die Geschwindigkeit der Codegenerierung zu konkurrieren. Ich nutze sie, um Lösungen zu entwickeln, die früher erheblich mehr Aufwand erfordert hätten. Meine Erfahrung ermöglicht es mir, diese Lösungen zu bewerten, Tests zu entwerfen und potenzielle Probleme zu erkennen.

## 13. Welche Kompetenzen benötigt der DBA der Zukunft?

Wenn ich heute ein Entwicklungsprogramm für Datenbankadministratoren für die kommenden Jahre vorbereiten würde, würde ich es in acht Bereiche unterteilen.

| Bereich | Kompetenzen |
|---|---|
| Database Internals | Storage Engine, Query Optimizer, Transaktionen, Sperren, Isolation |
| Performance Engineering | Execution Plans, Query Store, Wait Statistics, Benchmarking |
| Reliability Engineering | HA/DR, RPO/RTO, Observability, Incident Management |
| Automatisierung | PowerShell, Python, Git, CI/CD, Infrastructure as Code |
| Application Engineering | .NET, ORM, API, Connection Pooling, verteilte Transaktionen |
| Security Engineering | Kerberos, TLS, IAM, Least Privilege, Auditierung |
| Cloud & Platform Engineering | Verwaltete Dienste, Containerisierung, Kosten, hybride Architektur |
| AI Engineering | LLM, Embeddings, RAG, KI-Agenten, Evaluierung und Sicherheit von KI |

Das bedeutet nicht, dass jeder Administrator Experte in allen diesen Bereichen werden muss. Ich glaube jedoch, dass eine tiefe Spezialisierung auf Datenbanken in Verbindung mit dem Verständnis angrenzender Bereiche immer wertvoller werden wird.

Die Grundlagen von Datenbanken verlieren nicht an Bedeutung, nur weil künstliche Intelligenz aufgetaucht ist. Im Gegenteil: Sie bilden die Grundlage für die Bewertung der Qualität ihrer Empfehlungen.

## 14. Wird künstliche Intelligenz die Zahl der Administratoren verringern?

Das ist möglich. Ich möchte nicht behaupten, dass jede bestehende DBA-Stelle erhalten bleibt.

Durch Automatisierung können Organisationen mehr Instanzen mit weniger Administratoren betreiben. Aufgaben, die früher mehrere Stunden dauerten, können in wenigen Minuten erledigt werden.

Einige Stellen können verschwinden, andere zusammengelegt werden, wieder andere können ihren Verantwortungsumfang verändern.

Gleichzeitig müssen Organisationen die wachsende Komplexität von Umgebungen, neue Datenplattformen, Integrationen, KI-Modelle und die damit verbundenen Bedrohungen bewältigen.

Heute wissen wir nicht, wie die endgültige Bilanz dieser Veränderungen aussehen wird.

Ich glaube jedoch, dass das größte Risiko Stellen betrifft, deren Umfang sich auf wiederkehrende, klar definierte Tätigkeiten beschränkt.

Deshalb überlege ich lieber, wie ich KI nutzen kann, um ein effektiverer Engineer zu werden, statt mich zu fragen, ob KI den Administrator ersetzen wird.

## 15. Zusammenfassung

Ist der DBA tot? Meine Antwort lautet: Nein.

Das traditionelle Modell eines Administrators, dessen Arbeit vor allem darin besteht, wiederkehrende Vorgänge manuell durchzuführen, verliert jedoch allmählich an Bedeutung.

Ich sehe die Zukunft des Berufs in der Verbindung von tiefem technischem Wissen, Produktionserfahrung, Automatisierung, Systemarchitektur, Sicherheit, Verständnis geschäftlicher Anforderungen und verantwortungsvollem Einsatz künstlicher Intelligenz.

Mich interessiert nicht, das traditionelle Arbeitsmodell zu verteidigen, nur weil ich es seit vielen Jahren kenne. Mich interessiert die kontinuierliche Weiterentwicklung.

Künstliche Intelligenz ist eine weitere Technologie, die ich erlernen und bewusst einsetzen möchte.

Auch nach vielen Jahren Arbeit mit SQL Server finde ich noch Themen, die ich lernen muss, Probleme, die ich noch nie gelöst habe, und Mechanismen, die mich überraschen können. Für mich macht das einen der größten Werte dieses Berufs aus.

Ich fürchte mich nicht vor einer Technologie, die schneller als ich ein Skript schreiben kann.

Ich fürchte mich eher vor einer Welt, in der Menschen generierte Skripte ausführen, ohne ihre Folgen zu verstehen.

**Bei der Zukunft der Datenbankadministration geht es nicht um die Wahl zwischen Mensch und künstlicher Intelligenz. Es geht darum, menschliche Erfahrung, Automatisierung und KI zu verbinden, um zuverlässigere, sicherere und widerstandsfähigere Datenplattformen aufzubauen.**

**Der DBA ist nicht tot. Die Rolle entwickelt sich weiter. Und wir sollten es auch.**

## Fragen zur Diskussion

- Wie wird die Arbeit eines Datenbankadministrators im Jahr 2035 aussehen?
- Würdest du einem KI-Agenten die eigenständige Verwaltung eines produktiven SQL Servers anvertrauen?
- Wie bilden wir zukünftige Administratoren aus, wenn KI die meisten derzeit von Juniors erledigten Aufgaben übernimmt?
- Beschreibt der Begriff Database Engineer den heutigen Verantwortungsumfang besser als DBA?

## Quellen und weiterführende Materialien

1. Daniel Calbimonte, [Is the DBA dead?](https://www.mssqltips.com/sqlservertip/11782/is-the-dba-dead/), MSSQLTips.
2. [U.S. Bureau of Labor Statistics – Database Administrators and Architects](https://www.bls.gov/ooh/computer-and-information-technology/database-administrators.htm).
3. [U.S. Bureau of Labor Statistics – Occupational Projections and Worker Characteristics](https://www.bls.gov/emp/tables/occupational-projections-and-characteristics.htm).
4. [SQLManiak – GitHub-Projekte](https://github.com/marcinpytlik).

*Marcin Pytlik – SQLManiak*
