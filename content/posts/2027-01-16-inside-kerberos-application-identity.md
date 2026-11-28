---
title: "Inside Kerberos #7 — Trzy tożsamości, jedna aplikacja. Kogo naprawdę uwierzytelnia SQL Server?"
date: 2027-01-16T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-application-identity"
description: "Inside Kerberos #7 — Trzy tożsamości, jedna aplikacja. Kogo naprawdę uwierzytelnia SQL Server?"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "SQL Server 2022", "Authentication", "Connection Pooling"]
---

## 1. Trzy warstwy, trzy możliwe tożsamości

Użytkownik FIRMA\marcin loguje się na stacji roboczej i otwiera https://aplikacja.firma.pl. Aplikacja na serwerze A działa pod kontem FIRMA\aplikacja. SQL Server 2022 na SQLB.firma.pl nasłuchuje na TCP 1313. Przykład dotyczy domenowego Windows, aplikacji ASP.NET Core i Microsoft.Data.SqlClient; zakładamy poprawny DNS, TLS i Kerberos na pierwszym połączeniu. To odrębne laboratorium, nie konfiguracja produkcyjna.

![Trzy modele tożsamości](/images/inside-kerberos/07-application-identity.svg)

Uwierzytelnienie użytkownika w aplikacji, tożsamość procesu i tożsamość połączenia SQL nie są tym samym. Windows Authentication pozwala aplikacji rozpoznać użytkownika, ale nie przełącza automatycznie kontekstu wykonania. Konto usługi może mieć własny TGT (Ticket Granting Ticket), a użytkownik posiada niezależny TGT w swojej sesji logowania.

## 2. Pierwsze połączenie: klient do aplikacji

Klient żąda od KDC (Key Distribution Center) biletu do SPN (Service Principal Name) HTTP/aplikacja.firma.pl, chyba że posiada odpowiedni bilet w pamięci podręcznej. KDC wystawia bilet dla właściwego konta usługi; klient przedstawia go aplikacji przez Negotiate. Windows weryfikuje bilet i aplikacja otrzymuje tożsamość użytkownika. W IIS (Internet Information Services) konto akceptujące bilet zależy od konfiguracji kernel-mode authentication i useAppPoolCredentials. Nie przypisuj SPN do konta procesu bez sprawdzenia tej konfiguracji.

W ASP.NET Core HttpContext.User.Identity.Name opisuje tożsamość żądania, a WindowsIdentity.GetCurrent().Name — bieżącą tożsamość Windows wykonującego kod. Te wartości mogą się różnić.

## 3. Scenariusz A — konto aplikacji

```text
Server=tcp:SQLB.firma.pl,1313;Database=KerberosLab;
Integrated Security=True;Encrypt=True;TrustServerCertificate=False;
```

Trusted_Connection=True jest synonimem Integrated Security=True w SqlClient. Przy otwieraniu nowego fizycznego połączenia sterownik wykorzystuje bieżący kontekst Windows. Bez impersonacji jest to konto aplikacji. Jeśli odpowiedniego biletu nie ma w cache, konto aplikacji żąda biletu do MSSQLSvc/SQLB.firma.pl:1313 za pomocą własnego TGT. SQL Server akceptuje bilet i sprawdza uprawnienia konta aplikacji. KCD (Kerberos Constrained Delegation) nie jest potrzebna, gdy nie przekazujemy tożsamości użytkownika.

```sql
-- Tylko dedykowany lab; nadaj minimalne wymagane prawa w bazie.
CREATE LOGIN [FIRMA\aplikacja] FROM WINDOWS;
```

Użytkownik końcowy nie musi mieć loginu w SQL. Aplikacja musi egzekwować autoryzację biznesową. Oczekiwany ORIGINAL_LOGIN(): FIRMA\aplikacja; auth_scheme: KERBEROS (lub NTLM, jeżeli negocjacja i polityka na to pozwalają).

## 4. Scenariusz B — impersonacja i KCD

Aplikacja otwiera połączenie w kontekście użytkownika, np. przy użyciu WindowsIdentity.RunImpersonatedAsync w ASP.NET Core na Windows. Musi mieć odpowiedni token Windows, a nie tylko nazwę użytkownika lub obiekt ClaimsPrincipal. Token i polityka delegacji muszą pozwalać na dostęp do zdalnej usługi. Przy klasycznej KCD z pierwszym połączeniem Kerberos usługa uzyskuje przez S4U2Proxy nowy bilet do SQL w imieniu użytkownika, wykorzystując własny TGT i bilet dowodowy. SQL sprawdza prawa użytkownika lub jego grup.

```csharp
// Wewnątrz uwierzytelnionego żądania; cs zawiera Integrated Security=True.
if (HttpContext.User.Identity is not WindowsIdentity identity ||
    !identity.IsAuthenticated)
    throw new InvalidOperationException("Windows identity required.");

await WindowsIdentity.RunImpersonatedAsync(identity.AccessToken, async () =>
{
    await using var connection = new SqlConnection(cs);
    await connection.OpenAsync();
    // Wykonaj operację i zwolnij połączenie w tym samym kontekście.
});
```

To fragment ilustracyjny, nie kompletna aplikacja. Klasyczne KCD konfiguruje się na rzeczywistym principal usługi akceptującej pierwszy bilet (np. FIRMA\aplikacja), z docelowym SPN MSSQLSvc/SQLB.firma.pl:1313. Nie włączaj nieograniczonej delegacji. Samo ustawienie KCD nie uruchamia impersonacji. Brak delegacji może skutkować ANONYMOUS LOGON lub innym błędem; nie jest to jedyna możliwa przyczyna. Oczekiwany ORIGINAL_LOGIN(): FIRMA\marcin; auth_scheme: KERBEROS.

## 5. Scenariusz C — SQL Server Authentication

```text
Server=tcp:SQLB.firma.pl,1313;Database=KerberosLab;
Integrated Security=False;User ID=AppSqlLogin;Password=<secret>;
Encrypt=True;TrustServerCertificate=False;
```

Pierwsze połączenie do aplikacji nadal może korzystać z Kerberosa. Drugie wykorzystuje login i hasło SQL, nie TGT. Dla TDS 7.x (Tabular Data Stream) z TLS typowy przebieg to TCP, PreLogin, negocjacja TLS, LOGIN7 i odpowiedź logowania. SQL Server weryfikuje hasło wobec zapisanego skrótu oraz sprawdza stan konta i uprawnienia. W SQL Server 2022 typowy login instancji wymaga trybu mieszanego (Mixed Mode). Nie należy mylić tego z użytkownikiem zawartym w bazie (contained database user).

Jeżeli Integrated Security=True pozostaje w connection stringu, SqlClient ignoruje User ID i Password dla klasycznego logowania SQL. Nie przechowuj hasła w kodzie ani repozytorium: pobieraj je z kontrolowanego magazynu sekretów. Oczekiwany ORIGINAL_LOGIN(): AppSqlLogin; auth_scheme: SQL. SPN i KCD nie są wymagane dla tego połączenia SQL.

## 6. Pozostałe tożsamości Windows

Aplikacja desktopowa uruchomiona przez użytkownika i łącząca się bezpośrednio z SQL ma tylko jedno połączenie sieciowe do SQL; delegacja nie jest potrzebna. Jeśli proces na A działa jako gMSA (group Managed Service Account), Active Directory zarządza hasłem konta, a SQL widzi np. FIRMA\gMSA_App$. Przy Network Service, Local System lub koncie wirtualnym usługi na domenowym SERVERA, dostęp sieciowy we własnym kontekście używa zwykle konta komputera FIRMA\SERVERA$. Local Service przedstawia w sieci anonimowe poświadczenia; nie należy mylić go z Network Service. Dedykowane gMSA ogranicza współdzielenie tożsamości między usługami. Dla SQL lokalnego tożsamości tych kont mogą wyglądać inaczej.

## 7. Pula połączeń i audyt

SqlClient grupuje połączenia m.in. według dokładnego connection stringa i, przy uwierzytelnianiu zintegrowanym, tożsamości Windows. Wspólne konto aplikacji lub login SQL pozwala współdzielić pule między żądaniami w ramach procesu, przy zgodnych parametrach. Impersonacja może tworzyć osobne pule dla użytkowników. Open nie musi oznaczać nowego fizycznego połączenia ani nowego biletu. Close/Dispose zwykle zwraca połączenie do puli.

Aplikacja może przekazać zweryfikowaną tożsamość biznesową przez SESSION_CONTEXT (SQL Server 2016+). Ustawiaj ją parametryzowanym poleceniem po każdym logicznym otwarciu, przed operacjami biznesowymi. Nie przyjmuj dowolnego nagłówka HTTP jako tożsamości.

```csharp
await using var cmd = connection.CreateCommand();
cmd.CommandText = "EXEC sys.sp_set_session_context @key=N'BusinessUser', @value=@user;";
cmd.Parameters.Add("@user", SqlDbType.NVarChar, 256).Value = authenticatedUserName;
await cmd.ExecuteNonQueryAsync();
```

SESSION_CONTEXT to informacja przekazana przez aplikację, nie dowód Kerberos. Konto mające dostęp do sesji może co do zasady ustawiać jej kontekst; nie zastępuje to autoryzacji ani niezależnego audytu. Nie loguj haseł, tokenów ani biletów. Jeżeli używasz read_only, uwzględnij ograniczenia MARS i cykl życia połączeń; przykład celowo go nie ustawia.

## 8. Co widzi DBA?

```sql
SELECT ORIGINAL_LOGIN() AS OriginalLogin, SUSER_SNAME() AS SecurityContext,
       CONNECTIONPROPERTY('auth_scheme') AS AuthScheme,
       CONNECTIONPROPERTY('net_transport') AS Transport,
       CONNECTIONPROPERTY('local_tcp_port') AS LocalPort,
       SESSION_CONTEXT(N'BusinessUser') AS BusinessUser;
```

```sql
SELECT s.session_id,s.original_login_name,s.login_name,s.host_name,
       s.program_name,c.auth_scheme,c.client_net_address,c.local_tcp_port
FROM sys.dm_exec_sessions AS s
JOIN sys.dm_exec_connections AS c ON c.session_id=s.session_id
WHERE s.is_user_process=1;
```

Drugi raport wymaga odpowiednich uprawnień diagnostycznych (np. VIEW SERVER PERFORMANCE STATE w SQL Server 2022). HOST_NAME i APP_NAME są danymi klienta, a nie dowodem tożsamości. ORIGINAL_LOGIN pokazuje pierwotny login fizycznego połączenia; SUSER_SNAME może się zmienić przez EXECUTE AS.

| Model | Oczekiwany login SQL | auth_scheme | Delegacja użytkownika |
|---|---|---|---|
| Konto aplikacji | FIRMA\aplikacja | KERBEROS | Nie |
| Impersonacja + KCD | FIRMA\marcin | KERBEROS | Tak |
| SQL Authentication | AppSqlLogin | SQL | Nie |
| Desktop bezpośrednio | FIRMA\marcin | KERBEROS | Nie |
| gMSA | FIRMA\gMSA_App$ | KERBEROS | Nie |
| Network Service/System | FIRMA\SERVERA$ | KERBEROS lub NTLM | Nie |

Kerberos w DMV nie dowodzi delegacji. Porównaj oryginalny login i kontekst aplikacji, a w razie potrzeby zdarzenia KDC 4769. Wyniki w tabeli są oczekiwane, nie zmierzone.

## 9. Laboratorium i wnioski

W odizolowanej domenie przygotuj zwykłego użytkownika, oddzielne konto aplikacji, SPN HTTP i SQL, zaufany certyfikat, bazę KerberosLab i minimalne uprawnienia. Przetestuj trzy główne warianty na nowych fizycznych połączeniach (np. Pooling=False wyłącznie w teście), następnie z poolingiem. Wariant SQL wymaga dedykowanego loginu i bezpiecznego sekretu. Negatywny test bez KCD przeprowadź tylko w dedykowanym labie; odnotuj faktyczny komunikat, nie zakładaj konkretnego błędu. Zweryfikuj brak uprawnień do zapisu, jeżeli aplikacja ma tylko czytać. Nie modyfikuj istniejących kont i polityk produkcyjnych.

Preferuj gMSA i minimalne uprawnienia, gdy aplikacja sama egzekwuje autoryzację biznesową. Delegację stosuj wtedy, gdy rzeczywiście potrzebujesz tożsamości użytkownika w SQL. SQL Authentication jest odrębnym modelem i wymaga zarządzania sekretami.

**To, kim jesteś w aplikacji, nie musi oznaczać tego, kim jesteś w SQL Serverze.**

Dalej: impersonacja, Protocol Transition i RBCD (Resource-Based Constrained Delegation) w odcinku 8.

## Źródła

- [ASP.NET Core Windows Authentication](https://learn.microsoft.com/en-us/aspnet/core/security/authentication/windowsauth)
- [SqlClient connection string syntax](https://learn.microsoft.com/en-us/sql/connect/ado-net/connection-string-syntax)
- [SQL Server connection pooling](https://learn.microsoft.com/en-us/sql/connect/ado-net/sql-server-connection-pooling)
- [SESSION_CONTEXT](https://learn.microsoft.com/en-us/sql/t-sql/functions/session-context-transact-sql)
- [MS-SFU](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-sfu/)

[Materiały i skrypty](https://github.com/marcinpytlik/SQLManiak/tree/master/labs/InsideKerberos).
