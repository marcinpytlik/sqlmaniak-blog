---
title: "Osieroceni użytkownicy w SQL Server – od sp_change_users_login do migracji loginów bez zmiany hasła"
date: 2026-12-27T20:18:00+01:00
draft: true
translationKey: "sql-server-orphaned-users"
slug: "osieroceni-uzytkownicy-sql-server"
description: "Dlaczego RESTORE nie przenosi loginów, jak diagnozować niespójne SID i bezpiecznie przenieść login SQL Server 2016 do 2022 bez znajomości hasła."
categories: ["SQL Server"]
tags: ["SQL Server","SQL Server 2022","DBA","Bezpieczeństwo","Migracja","T-SQL"]
---

## Backup odtworzony. Dlaczego aplikacja nie działa?

Wyobraźmy sobie migrację z SQL Server 2016 do SQL Server 2022. RESTORE kończy się powodzeniem. Baza jest online, tabele dostępne, a aplikacja nadal nie potrafi się połączyć. Na przykład w dzienniku pojawia się błąd 18456.

W bazie istnieje użytkownik `apka`, ale na docelowej instancji nie ma jego loginu albo utworzono login o tej samej nazwie z innym SID. Administrator nie zna hasła zapisanego w konfiguracji aplikacji. Czy musi je zmienić?

Nie zawsze. Najpierw ustalmy, co rzeczywiście uległo zmianie.

Artykuł dotyczy klasycznych instancji SQL Server, ze szczególnym uwzględnieniem migracji 2016 → 2022. Polecenia modyfikujące stan należy najpierw sprawdzić w laboratorium i wykonywać w zatwierdzonym oknie serwisowym. Przykładowe nazwy są fikcyjne.

## 1. Login, user i SID

| Element | Zakres | Rola |
|---|---|---|
| Login | Instancja | Uwierzytelnienie i dostęp do serwera |
| User | Baza danych | Tożsamość w bazie, role i uprawnienia |
| SID | Identyfikator bezpieczeństwa | Powiązanie loginu z użytkownikiem |

Aplikacja uwierzytelnia się na instancji przy użyciu loginu, a w bazie otrzymuje tożsamość użytkownika o odpowiadającym SID. Nazwa może być inna. Backup bazy użytkownika zawiera informacje o użytkownikach i ich uprawnieniach bazodanowych, lecz nie przenosi loginów instancji ani ich hashy haseł z `master`.

**Ta sama nazwa loginu nie oznacza tej samej tożsamości.** Jeżeli utworzymy login ponownie bez zachowania SID, nawet przy identycznym haśle, użytkownik może nadal być osierocony.

## 2. Diagnostyka: najpierw SID, potem nazwa

Uruchamiam zapytanie w odtworzonej bazie, z konta administracyjnego mającego pełną widoczność metadanych. Pusta lista oznacza brak wykrytych osieroconych zwykłych użytkowników SQL tego rodzaju, a nie automatycznie poprawność wszystkich połączeń.

```sql
USE [TwojaBaza];
GO

SELECT dp.name AS DatabaseUser,
       dp.sid AS UserSID,
       dp.authentication_type_desc
FROM sys.database_principals AS dp
WHERE dp.type = 'S'
  AND dp.authentication_type_desc = 'INSTANCE'
  AND dp.principal_id > 4
  AND NOT EXISTS
  (
      SELECT 1
      FROM sys.server_principals AS sp
      WHERE sp.sid = dp.sid
        AND sp.type = 'S'
  );
```

Filtr obejmuje użytkowników SQL uwierzytelnianych przez instancję. Pomija `dbo`, `guest`, `INFORMATION_SCHEMA`, `sys`, użytkowników contained i WITHOUT LOGIN oraz tożsamości Windows. W przypadku ograniczonej widoczności metadanych login może wyglądać na nieistniejący, mimo że istnieje.

Następnie na instancji docelowej sprawdzam nazwę oczekiwanego loginu i SID użytkownika. Wstawiam rzeczywisty SID odczytany z poprzedniego zapytania. Nie jest to hash hasła.

```sql
USE [master];
GO
DECLARE @LoginName sysname = N'apka';
DECLARE @UserSID varbinary(85) = NULL; -- Fill in the SID from the database.

IF @UserSID IS NULL
    THROW 50001, 'Provide the database user SID.', 1;

SELECT name, type_desc, sid, is_disabled,
       default_database_name, default_language_name
FROM sys.server_principals
WHERE name = @LoginName OR sid = @UserSID;
```

Brak wyników oznacza, że nie znaleziono ani nazwy, ani SID. Login o oczekiwanej nazwie, lecz innym SID jest konfliktem do wyjaśnienia. Login o prawidłowym SID, ale innej nazwie może już być właściwie powiązany; aplikacja jednak nadal musi używać prawidłowej nazwy do logowania. Jeżeli ten sam SID znajduje się pod inną nazwą lub nieoczekiwanym typem principal, nie tworzę drugiego loginu w ciemno.

## 3. Historyczne rozwiązanie: sp_change_users_login

W starszych skryptach administracyjnych można spotkać dwa polecenia:

```sql
USE [TwojaBaza];
GO
EXEC sys.sp_change_users_login 'Report';
-- Historical example only:
-- EXEC sys.sp_change_users_login 'Auto_Fix', 'apka';
```

`Report` wykrywa osieroconych użytkowników SQL. `Auto_Fix` próbuje powiązać użytkownika z loginem o tej samej nazwie, a gdy login nie istnieje, wymaga podania hasła do nowego loginu. Nie odzyskuje poprzedniego hasła. Istniała również opcja `Update_One` mapująca użytkownika do wybranego loginu.

Procedura jest przestarzała. W nowych runbookach stosuję kwerendy katalogowe oraz `ALTER USER`. Nie uruchamiam `Auto_Fix` masowo w produkcji.

## 4. Współczesna naprawa: ALTER USER

Jeżeli właściwy login już istnieje i potwierdziliśmy, że reprezentuje tę samą tożsamość aplikacji, możemy skorygować mapowanie:

```sql
USE [TwojaBaza];
GO
ALTER USER [apka] WITH LOGIN = [apka];
```

Polecenie zmienia SID użytkownika na SID loginu. Istniejący użytkownik i przypisane mu członkostwo w rolach oraz uprawnienia pozostają. Hasło loginu nie ulega zmianie. Jeżeli istnieją już inne powiązania z tym SID, najpierw trzeba wyjaśnić konflikt; nie należy usuwać użytkowników lub loginów automatycznie.

### Generator propozycji naprawczych

Poniższy skrypt nie modyfikuje bazy. Przygotowuje polecenia dla osieroconych użytkowników, dla których istnieje aktywny login SQL o tej samej nazwie, i pomija login już powiązany z innym principalem w bazie.

```sql
USE [TwojaBaza];
GO

SELECT dp.name AS DatabaseUser,
       sp.name AS CandidateLogin,
       dp.sid AS UserSID,
       sp.sid AS LoginSID,
       N'ALTER USER ' + QUOTENAME(dp.name)
       + N' WITH LOGIN = ' + QUOTENAME(sp.name) + N';' AS ReviewCommand
FROM sys.database_principals AS dp
JOIN sys.server_principals AS sp
  ON sp.name COLLATE DATABASE_DEFAULT = dp.name
 AND sp.type = 'S'
 AND sp.is_disabled = 0
WHERE dp.type = 'S'
  AND dp.authentication_type_desc = 'INSTANCE'
  AND dp.principal_id > 4
  AND NOT EXISTS
      (SELECT 1 FROM sys.server_principals AS p
       WHERE p.sid = dp.sid AND p.type = 'S')
  AND NOT EXISTS
      (SELECT 1 FROM sys.database_principals AS p
       WHERE p.sid = sp.sid);
```

Porównanie nazw wykorzystuje kolację bazy danych, dlatego na instancjach o innej kolacji może zwrócić więcej niż jednego kandydata lub pominąć oczekiwanego. To pomoc do ręcznej weryfikacji, nie dowód tożsamości i nie automatyczna naprawa. Zatwierdzam każde mapowanie osobno z właścicielem aplikacji.

## 5. Brak loginu, nieznane hasło: migracja z zachowaniem SID i hasha

Jeżeli źródłowa instancja pozostaje dostępna, uprawniony DBA może przenieść istniejący login SQL bez odczytywania jawnego hasła. SQL Server 2016 i 2022 używają obsługiwanego formatu solonego hasha SHA-512. W przypadku innej pary wersji należy sprawdzić zgodność formatu; SQL Server 2025 wprowadza PBKDF, więc nie zakładam zgodności migracji wstecznej.

Microsoft opisuje wspierane podejście w KB 918992, w tym generator `sp_help_revlogin`. Nie jest to wbudowana procedura, lecz skrypt dostarczony w dokumentacji. Poniżej prostszy wariant dla **jednego, zatwierdzonego loginu aplikacyjnego**.

### Krok A. Na źródle

Potwierdzam, że SID loginu źródłowego odpowiada użytkownikowi w odtworzonej bazie. Do odczytu hasha potrzebne są właściwe uprawnienia (w SQL Server 2016 m.in. CONTROL SERVER, w SQL Server 2022 uprawnienie VIEW ANY CRYPTOGRAPHICALLY SECURED DEFINITION albo odpowiednio uprzywilejowany kontekst). Nie nadaję tych uprawnień kontu aplikacji.

Skrypt generuje poufny tekst polecenia i podstawowe metadane; nie wykonuje migracji. Login zostanie przygotowany jako wyłączony, aby można było odtworzyć ograniczenia dostępu przed jego aktywacją. Wykluczam wbudowany login `sa`.

```sql
USE [master];
GO
DECLARE @LoginName sysname = N'apka';

IF NOT EXISTS
(
    SELECT 1
    FROM sys.sql_logins
    WHERE name = @LoginName
      AND principal_id > 1
      AND password_hash IS NOT NULL
)
    THROW 50002, 'Login or password hash is unavailable.', 1;

SELECT name AS SourceLogin,
       sid AS SourceSID,
       default_database_name,
       default_language_name,
       is_disabled,
       is_policy_checked,
       is_expiration_checked,
       LOGINPROPERTY(name, 'IsLocked') AS IsLocked,
       LOGINPROPERTY(name, 'IsExpired') AS IsExpired,
       N'CREATE LOGIN ' + QUOTENAME(name)
       + N' WITH PASSWORD = '
       + CONVERT(nvarchar(max), password_hash, 1) + N' HASHED'
       + N', SID = ' + CONVERT(nvarchar(max), sid, 1)
       + N', DEFAULT_DATABASE = [master]'
       + N', CHECK_POLICY = '
       + CASE WHEN is_policy_checked = 1 THEN N'ON' ELSE N'OFF' END
       + N', CHECK_EXPIRATION = '
       + CASE WHEN is_expiration_checked = 1 THEN N'ON' ELSE N'OFF' END
       + N';'
       + N' ALTER LOGIN ' + QUOTENAME(name) + N' DISABLE;'
       AS RestrictedMigrationScript
FROM sys.sql_logins
WHERE name = @LoginName
  AND principal_id > 1
  AND password_hash IS NOT NULL;
```

**Wynik zawiera wrażliwy hash hasła.** Nie kopiuję go do ticketa, e-maila, publicznego repozytorium ani materiału szkoleniowego. Przenoszę go wyłącznie zatwierdzonym, zabezpieczonym kanałem, z ograniczonym dostępem i retencją.

### Krok B. Na celu

Ponownie sprawdzam konflikty nazwy i SID na instancji docelowej (zapytanie z sekcji 2, po potwierdzeniu zgodności SID źródłowego z użytkownikiem). Jeżeli login nie istnieje i jego tożsamość została zweryfikowana, uruchamiam wygenerowane polecenie na celu w kontrolowanym oknie. Przykład poniżej zawiera wyłącznie symbole zastępcze, nie można go wykonać w tej postaci.

```sql
-- Illustrative syntax only. The hex values are placeholders.
CREATE LOGIN [apka]
WITH PASSWORD = 0x... HASHED,
     SID = 0x...,
     DEFAULT_DATABASE = [master],
     CHECK_POLICY = ON,
     CHECK_EXPIRATION = OFF;
ALTER LOGIN [apka] DISABLE;
```

Polecenia CREATE i DISABLE wykonuję jako jedną kontrolowaną transakcję z obsługą błędów i rollbackiem, aby nie pozostawić niezweryfikowanego aktywnego loginu. Domyślna baza `master` pozwala przygotować login nawet przed dostępnością docelowej bazy. Następnie odtwarzam uzgodnioną bazę domyślną, język, członkostwa w rolach i uprawnienia instancji, w tym ewentualne DENY CONNECT SQL. Nie kopiuję przy tym nadmiarowych uprawnień.

Hash nie odtwarza całej historii haseł, blokady, daty wygaśnięcia, obowiązku zmiany hasła, mapowania credential ani praw serwerowych. Jeżeli źródłowy login jest wyłączony, zablokowany, wygasł lub ma odmowę dostępu, nie aktywuję go jako efekt uboczny migracji. W innych przypadkach aktywacja wymaga zatwierdzenia po weryfikacji. W razie zgodności SID nie wykonuję dodatkowego ALTER USER.

## 6. Co zrobić, gdy login już istnieje?

| Sytuacja na celu | Działanie |
|---|---|
| Brak nazwy i SID | Migracja zatwierdzonego loginu z hashem i SID |
| SID zgodny, nazwa inna | Potwierdzić mapowanie i nazwę używaną przez aplikację |
| Nazwa zgodna, SID inny | Zweryfikować tożsamość i zależności; rozważyć ALTER USER |
| SID zgodny, uwierzytelnienie zawodzi | Sprawdzić hasło, stan loginu, tryb uwierzytelniania i dziennik |
| Brak źródła i zabezpieczonej kopii hasha | Uzgodnić nowe hasło i zmianę konfiguracji |

Nie wykonuję DROP LOGIN tylko po to, aby rozwiązać konflikt nazwy. Login może być używany przez inne bazy lub przez zadania SQL Agent, posiadać uprawnienia serwerowe albo być właścicielem obiektów. Zmiana jego hasła może przerwać działanie innych aplikacji.

## 7. Weryfikacja: mapowanie to nie test logowania

Po wykonaniu zmian sprawdzam stan użytkownika w odtworzonej bazie.

```sql
USE [TwojaBaza];
GO

SELECT dp.name AS DatabaseUser,
       dp.sid AS DatabaseSID,
       sp.name AS ServerLogin,
       sp.sid AS ServerSID,
       sp.is_disabled,
       CASE
         WHEN sp.sid IS NULL THEN 'ORPHANED'
         WHEN sp.is_disabled = 1 THEN 'LOGIN_DISABLED'
         ELSE 'SID_OK'
       END AS MappingStatus
FROM sys.database_principals AS dp
LEFT JOIN sys.server_principals AS sp
    ON dp.sid = sp.sid AND sp.type = 'S'
WHERE dp.name = N'apka'
  AND dp.type = 'S'
  AND dp.authentication_type_desc = 'INSTANCE';
```

Brak wiersza oznacza, że nie znaleziono oczekiwanego zwykłego użytkownika SQL. `ORPHANED` wskazuje brak odpowiadającego loginu. `LOGIN_DISABLED` potwierdza istniejące mapowanie, ale wyłączony login. `SID_OK` wskazuje jedynie zgodność SID i brak flagi wyłączenia.

Ostateczny test wymaga rzeczywistego, nowego połączenia aplikacji (bez używania starej puli połączeń) za pomocą zatwierdzonych danych uwierzytelniających. Z poziomu autoryzowanej sesji można sprawdzić kontekst:

```sql
SELECT ORIGINAL_LOGIN() AS OriginalLogin,
       SUSER_SNAME() AS CurrentLogin,
       USER_NAME() AS DatabaseUser,
       DB_NAME() AS CurrentDatabase;
```

Sprawdzam także reprezentatywną operację biznesową z minimalnymi niezbędnymi uprawnieniami. Jeżeli występuje 18456, analizuję stan błędu w SQL Server Error Log i sprawdzam m.in. tryb mixed mode, hasło, stan loginu, CONNECT SQL i dostępność bazy domyślnej. Nie każdy 18456 oznacza osieroconego użytkownika. EXECUTE AS LOGIN może pomóc w sprawdzeniu autoryzacji, ale nie potwierdza znajomości hasła ani rzeczywistego logowania.

## 8. Konta Windows i środowiska HA

W przypadku tożsamości Windows nie istnieje hash hasła SQL do przeniesienia. Dla tej samej tożsamości domenowej można utworzyć login:

```sql
CREATE LOGIN [DOMENA\apka] FROM WINDOWS;
```

Sprawdzam SID i członkostwa grup. Przeniesienie do innej domeny wymaga planu mapowania tożsamości. W przypadku użytkowników contained proces jest odmienny; nie podlegają temu generatorowi.

W Always On Availability Groups loginy są obiektami instancji i należy je odpowiednio przygotować na każdej replice, na której aplikacja ma się uwierzytelniać po przełączeniu. Natomiast w SQL Server FCI węzły uruchamiają tę samą instancję z jej bazami systemowymi; nie tworzymy oddzielnego zestawu loginów na każdym węźle FCI. Przeniesienie bazy do innej instancji FCI nadal wymaga weryfikacji loginów.

## 9. Checklista DBA

- [ ] Zidentyfikuj użytkowników i loginy, sprawdź SID oraz typ uwierzytelniania.
- [ ] Ustal, czy naprawiasz mapowanie, czy migrujesz login.
- [ ] Zweryfikuj konflikty nazw i SID oraz zależności innych baz i SQL Agent.
- [ ] Przenieś zatwierdzony login z SID i hashem bez ujawniania hasha.
- [ ] Odtwórz właściwe ograniczenia dostępu, role, prawa i ustawienia domyślne.
- [ ] Zatwierdź niezbędne ALTER USER i aktywację loginu.
- [ ] Wykonaj rzeczywiste połączenie aplikacji i test reprezentatywnej operacji.
- [ ] Sprawdź scenariusz przełączenia awaryjnego, jeśli dotyczy.
- [ ] Zabezpiecz lub usuń tymczasowe pliki zawierające hashe zgodnie z polityką.

## Podsumowanie

Naprawa osieroconego użytkownika i migracja loginu to dwie różne operacje. ALTER USER naprawia mapowanie, lecz nie odtwarza hasła. Migracja loginu z SID i kompatybilnym hashem pozwala zachować dotychczasowe dane uwierzytelniające bez znajomości jawnego hasła, pod warunkiem właściwej konfiguracji dostępu.

**Dobra migracja SQL Server obejmuje nie tylko dane, ale również tożsamości i dostęp do danych.**

## Dokumentacja Microsoft

- [Troubleshoot orphaned users](https://learn.microsoft.com/en-us/sql/sql-server/failover-clusters/troubleshoot-orphaned-users-sql-server?view=sql-server-ver16)
- [Transfer logins and passwords between instances (KB 918992)](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/security/transfer-logins-passwords-between-instances)
- [sys.sql_logins](https://learn.microsoft.com/en-us/sql/relational-databases/system-catalog-views/sys-sql-logins-transact-sql?view=sql-server-ver16)
- [ALTER USER](https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-user-transact-sql?view=sql-server-ver16)
- [CREATE LOGIN](https://learn.microsoft.com/en-us/sql/t-sql/statements/create-login-transact-sql?view=sql-server-ver16)
- [sys.sp_change_users_login](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-change-users-login-transact-sql?view=sql-server-ver16)
- [Metadata Visibility Configuration](https://learn.microsoft.com/en-us/sql/relational-databases/security/metadata-visibility-configuration?view=sql-server-ver16)
