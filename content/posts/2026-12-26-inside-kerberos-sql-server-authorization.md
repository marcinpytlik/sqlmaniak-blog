---
title: "Inside Kerberos #4 — Kim jesteś, a co Ci wolno"
date: 2026-12-26T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-sql-server-authorization"
description: "Inside Kerberos — mechanizmy uwierzytelniania i praktyka administratora SQL Server, odcinek 4."
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "Active Directory", "SQL Server 2022"]
---

KDC może wystawić bilet nawet osobie bez loginu SQL. Po zaakceptowaniu biletu Windows udostępnia kontekst bezpieczeństwa z SID użytkownika i grupami (m.in. na podstawie PAC). SQL Server ustala własny token logowania i sprawdza dostęp do instancji, następnie bazy i obiektów.

```mermaid
flowchart TD
 A[Kerberos / SSPI] --> B[Windows security context]
 B --> C[SQL: loginy i grupy]
 C --> D{Efektywny CONNECT SQL?}
 D -->|Nie| E[Login failed]
 D -->|Tak| F[Mapowanie do bazy i CONNECT]
 F --> G[Uprawnienia do obiektu]
```


![Granica uwierzytelnienia i autoryzacji](/images/inside-kerberos/04-authorization.svg)

## Bilet nie jest loginem

KDC nie sprawdza katalogu sys.server_principals. Wystawienie Service Ticket oznacza, że spełniono wymagania Kerberosa dla usługi, nie że administrator SQL przyznał użytkownikowi dostęp. Po zaakceptowaniu biletu Windows udostępnia kontekst bezpieczeństwa, a SQL buduje swój token logowania.

### Przykład z grupą

KerberosLabUser należy do KerberosLabReaders. Na instancji istnieje login grupowy, lecz nie istnieje osobny login użytkownika. Silnik może dopuścić użytkownika poprzez grupę. Na poziomie bazy mapowanie i GRANT SELECT mogą być nadane tej samej grupie. Tożsamość w ORIGINAL_LOGIN pozostaje tożsamością użytkownika.

| Obserwacja | Warstwa |
|---|---|
| auth_scheme = KERBEROS | Uwierzytelnianie połączenia |
| sys.login_token | Kontekst serwerowy |
| sys.user_token | Kontekst bazy |
| HAS_PERMS_BY_NAME | Efektywne uprawnienia |

DENY może ograniczyć prawa uzyskane przez inne grupy, z wyjątkami wynikającymi z modelu uprawnień SQL (np. sysadmin). Nie używaj konta sysadmin do testowania zwykłych odmów. Sam błąd 18456 nie pozwala jednoznacznie ustalić przyczyny. Sprawdź numer stanu (State) oraz opis błędu w dzienniku błędów SQL Servera (Error Log).

### Pytanie kontrolne

Czy zmiana członkostwa w AD natychmiast zmieni wszystkie aktywne sesje SQL? Nie. Tokeny, bilety i istniejące połączenia mają własny cykl życia. Testuj w świeżej sesji, po odświeżeniu poświadczeń.

## LAB: konto zwykłe, dostęp przez grupę

W odizolowanej domenie utwórz grupę FIRMA\KerberosLabReaders i dodaj do niej KerberosLabUser. Odśwież sesję logowania użytkownika, aby członkostwo było widoczne. Na SQL A administrator tworzy wyłącznie dedykowane obiekty (zakładamy, że jeszcze nie istnieją):

```sql
CREATE LOGIN [FIRMA\KerberosLabReaders] FROM WINDOWS;
GO
CREATE DATABASE KerberosLab;
GO
USE KerberosLab;
CREATE USER [FIRMA\KerberosLabReaders] FOR LOGIN [FIRMA\KerberosLabReaders];
CREATE TABLE dbo.Probe(Id int PRIMARY KEY);
INSERT dbo.Probe VALUES (1);
GRANT SELECT ON dbo.Probe TO [FIRMA\KerberosLabReaders];
GO
```

Zaloguj się jako KerberosLabUser, wybierając KerberosLab:

```sql
SELECT ORIGINAL_LOGIN(), SUSER_SNAME(), USER_NAME();
SELECT name,type,usage,sid FROM sys.login_token;
SELECT name,type,usage,sid FROM sys.user_token;
SELECT HAS_PERMS_BY_NAME(NULL,NULL,'CONNECT SQL') AS CanConnect;
SELECT * FROM dbo.Probe;
```

Oczekuj odczytu jednego wiersza, bez indywidualnego loginu użytkownika. Próba INSERT powinna zostać odrzucona, jeśli użytkownik nie ma innych praw. Administrator może wykonać xp_logininfo z opcją all, aby sprawdzić ścieżki dostępu; wynik zależy od dostępności AD i obsługiwanych typów grup.

Test negatywny: użyj innego zwykłego użytkownika bez loginu i grup dających dostęp; oczekuj 18456, mimo możliwości pobrania biletu. Nie zmieniaj praw istniejących kont.

Sprzątanie po zakończeniu całej serii: administrator usuwa wyłącznie utworzoną bazę i dedykowany login, po zamknięciu sesji; nie używaj tych nazw, jeśli już istnieją.

## Wniosek

SID i efektywne prawa są ważniejsze niż sama nazwa. DENY, role i kontekst wykonania mogą zmieniać wynik. **KCD nie daje `SELECT`.** Ograniczona delegacja Kerberos (Kerberos Constrained Delegation, KCD), którą omówimy w odcinku 5, pozwala usłudze reprezentować użytkownika wobec określonych usług docelowych. Nie nadaje jednak uprawnień do danych — o nich nadal decyduje docelowy SQL Server.

Dalej: [Double Hop](/posts/2027-01-02-inside-kerberos-double-hop/).

Źródło: [Database Engine permissions](https://learn.microsoft.com/en-us/sql/relational-databases/security/permissions-database-engine).

[Materiały laboratoryjne i skrypty](https://github.com/marcinpytlik/SQLManiak/tree/docs/inside-kerberos-series/labs/InsideKerberos).
