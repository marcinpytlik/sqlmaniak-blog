---
title: "The DBA Is Not Dead. The Traditional DBA Role Is."
date: 2026-12-06T08:00:00+01:00
draft: false
translationKey: "the-dba-is-not-dead"
description: "Przyszłość zawodu DBA w erze AI: doświadczenie produkcyjne, automatyzacja, architektura, odpowiedzialność i kształcenie przyszłych administratorów."
categories: ["Database Administration", "SQL Server"]
tags: ["DBA", "AI", "Automation", "Database Architecture", "Career", "SQL Server"]
---

*Administrator baz danych nie umarł. Zmienia się jego tradycyjna rola.*

## 1. Czy właśnie obserwujemy koniec zawodu DBA?

24 listopada 2026 roku na portalu MSSQLTips ukazał się artykuł Daniela Calbimonte'a zatytułowany [Is the DBA dead?](https://www.mssqltips.com/sqlservertip/11782/is-the-dba-dead/).

Przeczytałem go z dużym zainteresowaniem, ponieważ dotyczy zawodu, z którym jestem związany od wielu lat. Do napisania tego artykułu skłoniła mnie nie tylko wspomniana publikacja, ale również rozmowy z moim kolegą Arkiem, podczas których wielokrotnie poruszaliśmy temat przyszłości zawodu DBA, rozwoju sztucznej inteligencji oraz zmieniającej się roli administratorów baz danych.

Postanowiłem więc podzielić się własnymi przemyśleniami, obserwacjami i doświadczeniami, które zebrałem przez lata pracy zawodowej oraz działalności dydaktycznej.

Jako administrator SQL Server, architekt, Microsoft Certified Trainer od 2005 roku oraz wykładowca akademicki miałem okazję obserwować kilka pokoleń technologii bazodanowych.

Widziałem, jak zmieniały się systemy operacyjne, architektury procesorów, podsystemy dyskowe, narzędzia administracyjne, języki programowania i sposoby budowania aplikacji. Obserwowałem rozwój wirtualizacji, rozwiązań wysokiej dostępności, chmury obliczeniowej, automatyzacji i DevOps.

Dzisiaj obserwuję kolejną transformację — rozwój sztucznej inteligencji.

Za każdym razem pojawiało się podobne pytanie: **Czy administrator baz danych będzie jeszcze potrzebny?**

Moim zdaniem również tym razem zadajemy niewłaściwe pytanie. Nie powinniśmy pytać, czy zawód DBA przetrwa. Powinniśmy zapytać, jak będzie wyglądał zawód DBA za pięć lub dziesięć lat.

## 2. Już wcześniej mieliśmy przestać być potrzebni

Sztuczna inteligencja nie jest pierwszą technologią, która zmienia sposób pracy administratorów.

| Technologia | Wpływ na pracę DBA |
|---|---|
| Graficzne narzędzia administracyjne | Uproszczenie codziennych operacji |
| Wirtualizacja | Uniezależnienie od części infrastruktury fizycznej |
| PowerShell | Automatyzacja powtarzalnych czynności |
| Cloud Computing | Przeniesienie części odpowiedzialności na dostawcę usług |
| DevOps | Integracja administracji z procesem wytwarzania oprogramowania |
| Infrastructure as Code | Deklaratywne zarządzanie infrastrukturą |
| Artificial Intelligence | Automatyzacja części analizy, diagnostyki i tworzenia rozwiązań |
| AI Agents | Możliwość autonomicznego wykonywania wieloetapowych zadań |

Każda z tych technologii zmniejszała zapotrzebowanie na wykonywanie pewnych czynności manualnych. Jednocześnie każda z nich tworzyła nowe problemy, nowe obowiązki i nowe obszary odpowiedzialności.

Wirtualizacja nie wyeliminowała administratorów. Chmura nie wyeliminowała administratorów. Automatyzacja również ich nie wyeliminowała.

Zmieniły się natomiast kompetencje wymagane od osób wykonujących ten zawód. Uważam, że sztuczna inteligencja przyspieszy ten proces, choć skala zmian może być większa niż w przypadku wcześniejszych technologii.

## 3. Od administratora serwera do inżyniera platformy danych

W tradycyjnym modelu pracy administrator SQL Server był odpowiedzialny przede wszystkim za instalację i konfigurację instancji, wykonywanie kopii zapasowych, odtwarzanie baz danych, zarządzanie indeksami i statystykami, monitoring wydajności, uprawnienia, aktualizacje oraz rozwiązywanie problemów produkcyjnych.

Wszystkie te zadania są nadal ważne. Jednak coraz więcej z nich można realizować automatycznie, a część może być wykonywana przez dostawcę zarządzanej usługi bazodanowej.

Współczesny administrator coraz częściej musi rozumieć również architekturę aplikacji, mechanizmy ORM, protokoły uwierzytelniania, systemy rozproszone, konteneryzację, procesy CI/CD oraz bezpieczeństwo całego środowiska.

Nie wystarczy już znać SQL Server. Trzeba rozumieć jego miejsce w całym ekosystemie informatycznym organizacji.

| Model | Główny obszar odpowiedzialności |
|---|---|
| Traditional DBA | Administracja instancjami i bazami danych |
| Automation DBA | Automatyzacja procesów administracyjnych |
| Database Reliability Engineer | Niezawodność i obserwowalność platformy danych |
| Database Platform Engineer | Budowanie i utrzymywanie platform bazodanowych |
| Database Architect | Projektowanie architektury i strategii danych |
| AI-Augmented Database Engineer | Wykorzystanie AI w zarządzaniu, diagnostyce i projektowaniu |

Nie jest to formalna klasyfikacja stanowisk ani obowiązkowa ścieżka kariery. Jest to mój sposób przedstawienia zmian, które obserwuję w branży.

## 4. AI potrafi napisać skrypt. Czy wie, kiedy go nie uruchamiać?

Wygenerowanie skryptu T-SQL przestało być dużym wyzwaniem. Wystarczy poprosić model AI o przygotowanie skryptu przebudowującego indeksy w bazie danych.

Jedną z możliwych odpowiedzi będzie:

```sql
ALTER INDEX ALL
ON dbo.LargeTable
REBUILD;
```

Technicznie poprawne polecenie. Ale czy właściwe?

Wyobraźmy sobie produkcyjne środowisko SQL Server, w którym pojedyncza baza danych ma 40 TB.

Czy przed wykonaniem takiego polecenia sprawdziliśmy:

- rozmiary indeksów i poszczególnych partycji,
- dostępne miejsce w transaction log,
- przepustowość podsystemu dyskowego,
- wpływ operacji na aktywne transakcje,
- dostępność TempDB,
- okno serwisowe,
- wpływ na mechanizmy replikacji lub wysokiej dostępności,
- konsekwencje przerwania operacji,
- rzeczywistą potrzebę przebudowy indeksów?

Czy przebudowa indeksu jest w ogóle rozwiązaniem problemu, który próbujemy rozwiązać?

W środowiskach, z którymi pracuję, operujemy na dziesiątkach terabajtów danych, miliardach rekordów i tysiącach indeksów. W takiej skali poprawność składni stanowi zaledwie niewielką część problemu.

Model AI może pomóc przeanalizować wszystkie wymienione aspekty, jeśli dostarczymy mu odpowiedni kontekst, metryki i ograniczenia. Nie oznacza to jednak, że automatycznie uzyska pełną wiedzę o środowisku produkcyjnym.

**Wartością doświadczonego administratora nie jest wyłącznie umiejętność napisania polecenia. Jest nią również umiejętność podjęcia decyzji, czy dane polecenie powinno zostać wykonane.**

## 5. Backup nie jest strategią Disaster Recovery

AI bez większego problemu przygotuje polecenie:

```sql
BACKUP DATABASE [ProductionDB]
TO DISK = N'X:\Backup\ProductionDB.bak'
WITH COMPRESSION, CHECKSUM, STATS = 5;
```

Może także wygenerować harmonogram wykonywania kopii zapasowych, skrypt odtwarzania bazy danych czy rozwiązanie monitorujące poprawność wykonywania backupów.

Ale strategia Disaster Recovery nie kończy się na wykonaniu polecenia BACKUP. To dopiero początek.

| Obszar | Pytanie, na które musimy odpowiedzieć |
|---|---|
| RPO | Ile danych organizacja może utracić? |
| RTO | Jak długo system może pozostawać niedostępny? |
| Recovery | Ile rzeczywiście trwa odtworzenie bazy? |
| Security | Czy kopie są chronione przed nieautoryzowanym dostępem i ransomware? |
| Dependencies | Czy po odtworzeniu bazy będą działały aplikacje i integracje? |
| Testing | Kiedy ostatnio wykonano pełny test odtworzeniowy? |
| Business Continuity | W jakiej kolejności należy przywracać systemy? |

W przypadku wieloterabajtowych baz danych czas odtwarzania może być jednym z najważniejszych parametrów projektowych.

Nie interesuje mnie wyłącznie informacja, że backup zakończył się statusem SUCCESS. Interesuje mnie możliwość przywrócenia działalności organizacji w wymaganym czasie.

AI może pomóc w przygotowaniu i wykonaniu testów odtworzeniowych. Może analizować ich wyniki i wskazywać słabe punkty. Jednak to organizacja musi określić dopuszczalne ryzyko, zapewnić odpowiednie zasoby i zweryfikować skuteczność całej strategii.

**Backup jest operacją techniczną. Disaster Recovery jest zdolnością organizacji do odtworzenia działania systemów.**

## 6. Database High Availability nie oznacza Application High Availability

Możemy zbudować poprawnie działający Failover Cluster Instance, skonfigurować Availability Groups, redundantne połączenia sieciowe oraz odpowiednią infrastrukturę dyskową. Możemy przeprowadzić udany failover.

SQL Server będzie dostępny. Ale czy aplikacja również będzie dostępna?

Co stanie się z aktywnymi połączeniami podczas przełączenia? Czy aplikacja posiada odpowiednią strategię ponawiania operacji? Czy ponowienie transakcji nie spowoduje podwójnego wykonania operacji biznesowej?

Jak zachowa się connection pool? Czy zależności aplikacji, system DNS oraz infrastruktura uwierzytelniania są przygotowane na awarię? Czy aplikacja korzystająca z Entity Framework Core poprawnie obsłuży błędy przejściowe?

To właśnie dlatego interesują mnie zagadnienia, które znajdują się na styku administracji, architektury i programowania. Administrator, który rozumie wyłącznie mechanizmy SQL Server, widzi tylko fragment całego systemu.

**SQL Server can be highly available while the application is not.**

Przyszłość zawodu DBA widzę między innymi w umiejętności patrzenia na dostępność systemu z perspektywy całej usługi biznesowej.

## 7. AI jako narzędzie inżyniera

Nie jestem przeciwnikiem sztucznej inteligencji. Wręcz przeciwnie.

Wykorzystuję ją zarówno podczas pracy nad zagadnieniami bazodanowymi, jak i podczas tworzenia oprogramowania, dokumentacji, testów oraz projektowania architektury.

Widzę ogromną wartość AI w analizie planów wykonania zapytań, interpretacji Wait Statistics, analizie danych Query Store, generowaniu skryptów diagnostycznych, tworzeniu testów regresyjnych, analizie kodu źródłowego, przygotowywaniu scenariuszy awaryjnych, tworzeniu dokumentacji technicznej, analizie konfiguracji zabezpieczeń i projektowaniu alternatywnych rozwiązań architektonicznych.

Jednak korzystanie z AI nie powinno oznaczać bezwarunkowego akceptowania jej odpowiedzi.

W pracy inżynierskiej nadal potrzebujemy hipotezy, eksperymentu, pomiaru, analizy wyników i możliwości powtórzenia testu.

Wygenerowany kod nie jest dowodem poprawności. Wygenerowana rekomendacja nie jest dowodem jej skuteczności. Wygenerowana dokumentacja nie jest dowodem, że opisany w niej mechanizm rzeczywiście działa.

**AI może przyspieszyć proces inżynierski, ale nie powinno zastępować procesu weryfikacji.**

## 8. Od administratora wykorzystującego AI do administratora zarządzającego AI

Obecnie wiele osób wykorzystuje sztuczną inteligencję jako narzędzie konwersacyjne. Zadajemy pytania, generujemy kod, analizujemy wyniki.

Kolejnym etapem są agenci AI, którzy mogą korzystać z narzędzi, wykonywać zapytania, analizować telemetrykę i podejmować działania w ramach zdefiniowanych uprawnień.

Wyobrażam sobie środowisko, w którym agent AI:

1. Wykrywa pogorszenie wydajności zapytania.
2. Pobiera dane z Query Store.
3. Porównuje historyczne plany wykonania.
4. Analizuje Wait Statistics.
5. Przygotowuje hipotezę dotyczącą przyczyny problemu.
6. Proponuje rozwiązanie.
7. Weryfikuje je w środowisku testowym.
8. Przedstawia wyniki oraz potencjalne ryzyko.
9. Przekazuje rekomendację administratorowi do zatwierdzenia.

Czy wszystkie te operacje muszą być wykonywane manualnie przez człowieka? Nie.

Czy agent powinien mieć nieograniczony dostęp do środowiska produkcyjnego? Również nie.

W takim modelu pojawiają się nowe obowiązki: Least Privilege, Separation of Duties, Human-in-the-loop, audyt operacji, ochrona danych przekazywanych do modeli, kontrola kosztów, ograniczanie zakresu zmian, zarządzanie tożsamością agentów i ochrona przed Prompt Injection.

Moim zdaniem zarządzanie agentami AI działającymi w obrębie platform danych może stać się jedną z przyszłych specjalizacji administratorów. Ktoś będzie musiał zaprojektować mechanizmy kontroli, które pozwolą korzystać z automatyzacji bez nieakceptowalnego ryzyka.

## 9. Chmura nie eliminuje odpowiedzialności

Usługi takie jak Azure SQL Database zmieniają zakres obowiązków administratora. Dostawca usługi może przejąć odpowiedzialność za sprzęt, aktualizacje systemu, część operacji serwisowych, automatyczne kopie zapasowe oraz mechanizmy wysokiej dostępności.

Nadal jednak pozostają obszary związane z projektowaniem modeli danych, optymalizacją zapytań, bezpieczeństwem logicznym, zarządzaniem kosztami, klasyfikacją danych, integracją z aplikacjami, cyklem życia danych, zgodnością z wymaganiami regulacyjnymi i strategią odzyskiwania.

Przeniesienie bazy danych do chmury nie oznacza automatycznie rozwiązania wszystkich problemów.

Źle zaprojektowane zapytanie pozostanie źle zaprojektowanym zapytaniem. Nieefektywna aplikacja nadal będzie nieefektywna. Niewłaściwie skonfigurowane uprawnienia nadal będą stanowiły zagrożenie.

Zmienia się natomiast model współodpowiedzialności. Zamiast zarządzać fizycznym serwerem, coraz częściej zarządzamy usługą, jej konfiguracją, zachowaniem i kosztami.

## 10. Co rzeczywiście mówi rynek pracy?

W artykule Daniela Calbimonte'a pojawia się odniesienie do prognoz amerykańskiego Bureau of Labor Statistics.

Warto rozróżnić wzrost zatrudnienia w całym okresie prognozy od wzrostu rocznego. W prognozie BLS dla okresu 2025–2035 zatrudnienie administratorów i architektów baz danych łącznie ma wzrosnąć o około 4% w ciągu dekady, a nie o 4% każdego roku.

| Grupa zawodowa | Prognozowana zmiana zatrudnienia 2025–2035 |
|---|---:|
| Database Administrators | Około 0% |
| Database Architects | Około +9% |
| Database Administrators and Architects | Około +4% |

Dane te dotyczą rynku amerykańskiego. Nie można ich bezpośrednio odnosić do Polski ani traktować jako gwarancji przyszłego zatrudnienia. Nie dowodzą również, że AI jest bezpośrednią przyczyną obserwowanych zmian.

Pokazują jednak interesujący kierunek — przewidywane zapotrzebowanie na kompetencje architektoniczne rośnie szybciej niż na tradycyjną administrację bazami danych.

Źródło: [U.S. Bureau of Labor Statistics – Database Administrators and Architects](https://www.bls.gov/ooh/computer-and-information-technology/database-administrators.htm).

## 11. Największe zagrożenie, o którym mówi się zbyt mało

Jako wykładowca i trener zwracam uwagę na jeszcze jeden problem. Co stanie się z rozwojem młodych administratorów?

W tradycyjnym modelu Junior DBA rozpoczynał od prostych czynności. Uczył się wykonywania kopii zapasowych, odtwarzania baz danych, konfiguracji uprawnień, analizy logów, tworzenia skryptów i diagnozowania podstawowych problemów.

Stopniowo zdobywał doświadczenie. Popełniał błędy w środowiskach laboratoryjnych. Obserwował zachowanie systemu. Z czasem zaczynał rozumieć, dlaczego poszczególne mechanizmy działają w określony sposób.

Dzisiaj wiele z tych czynności może wykonać za niego sztuczna inteligencja.

I właśnie tutaj pojawia się pewien paradoks.

**Jeżeli AI przejmie zadania Junior DBA, to w jaki sposób przyszli administratorzy zdobędą doświadczenie niezbędne do pracy na poziomie Senior DBA?**

Kto za dziesięć lat będzie weryfikował rekomendacje generowane przez sztuczną inteligencję?

Nie możemy oczekiwać, że doświadczeni specjaliści pojawią się bez przejścia procesu zdobywania doświadczenia.

Dlatego uważam, że musimy zmienić również sposób nauczania. Nie powinniśmy zabraniać studentom korzystania z AI. Powinniśmy uczyć ich:

- zadawania właściwych pytań,
- rozumienia mechanizmów wewnętrznych,
- krytycznej analizy odpowiedzi,
- przygotowywania eksperymentów,
- mierzenia wydajności,
- weryfikowania hipotez,
- identyfikowania błędnych założeń,
- przewidywania konsekwencji zmian.

Nie wystarczy, że student potrafi wygenerować działający skrypt. Powinien również potrafić wyjaśnić, dlaczego ten skrypt działa, kiedy przestanie działać i jakie może mieć skutki uboczne.

**Musimy uczyć rozumienia technologii, a nie tylko korzystania z technologii.**

## 12. Jak sam przygotowuję się do przyszłości?

W ostatnich latach coraz częściej wychodzę poza tradycyjny zakres obowiązków administratora SQL Server. Rozwijam własne projekty, które łączą różne obszary informatyki.

| Projekt | Obszar rozwoju |
|---|---|
| SQLManiak.SemanticSearch | Embeddings, semantic search, hybrid search, lokalne modele AI |
| SQLManiak.DBAMonitor | Automatyzacja, monitoring, diagnostyka i observability |
| SQLManiak.ChatArchive | Architektura danych, archiwizacja, REST API i API Gateway |
| SQLManiak.SecretStore | Security Engineering, DPAPI, kontrola dostępu |
| InvoiceOps | .NET, Entity Framework Core, projektowanie systemów i integracje |
| EF Core oczami DBA | Współpraca świata aplikacji ze światem baz danych |
| Inside Kerberos | Uwierzytelnianie, delegacja i architektura bezpieczeństwa |

Nie wymieniam tych projektów dlatego, że każdy administrator musi zostać programistą, specjalistą AI lub ekspertem od cyberbezpieczeństwa. Wymieniam je, ponieważ pokazują mój własny kierunek rozwoju.

SQL Server nadal pozostaje podstawą mojej pracy zawodowej. Rozszerzam jednak zakres kompetencji o technologie, które pozwalają mi lepiej rozumieć otoczenie platformy bazodanowej.

Nie próbuję konkurować ze sztuczną inteligencją w szybkości generowania kodu. Wykorzystuję ją do budowania rozwiązań, których przygotowanie wcześniej wymagałoby znacznie większego nakładu pracy. Moje doświadczenie pozwala mi oceniać te rozwiązania, projektować testy oraz identyfikować potencjalne problemy.

## 13. Jakich kompetencji będzie potrzebował DBA przyszłości?

Gdybym dzisiaj miał przygotować program rozwoju administratora baz danych na najbliższe lata, podzieliłbym go na osiem obszarów.

| Obszar | Kompetencje |
|---|---|
| Database Internals | Storage Engine, Query Optimizer, transakcje, blokady, izolacja |
| Performance Engineering | Execution Plans, Query Store, Wait Statistics, benchmarking |
| Reliability Engineering | HA/DR, RPO/RTO, observability, incident management |
| Automation | PowerShell, Python, Git, CI/CD, Infrastructure as Code |
| Application Engineering | .NET, ORM, API, connection pooling, transakcje rozproszone |
| Security Engineering | Kerberos, TLS, IAM, Least Privilege, audyt |
| Cloud & Platform Engineering | Usługi zarządzane, konteneryzacja, koszty, architektura hybrydowa |
| AI Engineering | LLM, embeddings, RAG, AI Agents, ewaluacja i bezpieczeństwo AI |

Nie oznacza to, że każdy administrator musi być ekspertem we wszystkich tych dziedzinach. Uważam jednak, że głęboka specjalizacja bazodanowa połączona ze zrozumieniem sąsiednich obszarów będzie coraz bardziej wartościowa.

Fundamenty baz danych nie przestają być ważne tylko dlatego, że pojawiła się sztuczna inteligencja. Wręcz przeciwnie. Stają się podstawą pozwalającą ocenić jakość jej rekomendacji.

## 14. Czy sztuczna inteligencja zmniejszy liczbę administratorów?

To możliwe. Nie zamierzam twierdzić, że każde obecne stanowisko DBA zostanie zachowane.

Organizacje mogą dzięki automatyzacji utrzymywać większą liczbę instancji przy mniejszej liczbie administratorów. Zadania, które wcześniej wymagały kilku godzin, mogą być wykonywane w ciągu kilku minut.

Część stanowisk może zniknąć, inne zostaną połączone, a jeszcze inne zmienią zakres odpowiedzialności.

Jednocześnie organizacje będą musiały zarządzać rosnącą złożonością środowisk, nowymi platformami danych, integracjami, modelami AI oraz związanymi z nimi zagrożeniami.

Nie wiemy dzisiaj, jaki będzie ostateczny bilans tych zmian.

Uważam jednak, że największe ryzyko dotyczy stanowisk, których zakres ogranicza się do powtarzalnych, dobrze zdefiniowanych czynności.

Dlatego zamiast zastanawiać się, czy AI zastąpi administratora, wolę zastanawiać się, jak wykorzystać AI, aby stać się skuteczniejszym inżynierem.

## 15. Podsumowanie

Czy DBA jest martwy? Moja odpowiedź brzmi: nie.

Natomiast tradycyjny model administratora, którego praca polega przede wszystkim na manualnym wykonywaniu powtarzalnych operacji, stopniowo traci na znaczeniu.

Przyszłość zawodu widzę w połączeniu głębokiej wiedzy technicznej, doświadczenia produkcyjnego, automatyzacji, architektury systemów, bezpieczeństwa, rozumienia potrzeb biznesowych i odpowiedzialnego wykorzystania sztucznej inteligencji.

Nie jestem zainteresowany obroną tradycyjnego modelu pracy tylko dlatego, że znam go od wielu lat. Jestem zainteresowany dalszym rozwojem.

Sztuczna inteligencja jest kolejną technologią, której chcę się nauczyć i którą chcę świadomie wykorzystywać.

Po wielu latach pracy z SQL Server nadal znajduję zagadnienia, których muszę się nauczyć, problemy, których wcześniej nie rozwiązywałem, i mechanizmy, które potrafią mnie zaskoczyć. I właśnie to jest dla mnie jedną z największych wartości tego zawodu.

Nie obawiam się technologii, która potrafi napisać skrypt szybciej ode mnie.

Bardziej obawiam się świata, w którym ludzie wykonują wygenerowane skrypty, nie rozumiejąc ich konsekwencji.

**Przyszłość administracji bazami danych nie polega na wyborze pomiędzy człowiekiem a sztuczną inteligencją. Polega na połączeniu ludzkiego doświadczenia, automatyzacji i AI w celu budowania bardziej niezawodnych, bezpiecznych i odpornych platform danych.**

**The DBA is not dead. The role is evolving. And so should we.**

## Pytania do dyskusji

- Jak będzie wyglądała praca administratora baz danych w 2035 roku?
- Czy powierzyłbyś agentowi AI samodzielne zarządzanie produkcyjnym SQL Server?
- Jak będziemy kształcić przyszłych administratorów, jeżeli AI przejmie większość zadań wykonywanych obecnie przez juniorów?
- Czy określenie Database Engineer lepiej opisuje współczesny zakres odpowiedzialności niż DBA?

## Źródła i materiały uzupełniające

1. Daniel Calbimonte, [Is the DBA dead?](https://www.mssqltips.com/sqlservertip/11782/is-the-dba-dead/), MSSQLTips.
2. [U.S. Bureau of Labor Statistics – Database Administrators and Architects](https://www.bls.gov/ooh/computer-and-information-technology/database-administrators.htm).
3. [U.S. Bureau of Labor Statistics – Occupational Projections and Worker Characteristics](https://www.bls.gov/emp/tables/occupational-projections-and-characteristics.htm).
4. [SQLManiak – projekty GitHub](https://github.com/marcinpytlik).

*Marcin Pytlik – SQLManiak*
