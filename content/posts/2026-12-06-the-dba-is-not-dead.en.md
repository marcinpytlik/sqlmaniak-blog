---
title: "The DBA Is Not Dead. The Traditional DBA Role Is."
date: 2026-12-06T08:00:00+01:00
draft: false
translationKey: "the-dba-is-not-dead"
description: "The future of the DBA profession in the AI era: production experience, automation, architecture, responsibility and educating future administrators."
categories: ["Database Administration", "SQL Server"]
tags: ["DBA", "AI", "Automation", "Database Architecture", "Career", "SQL Server"]
---

*The database administrator is not dead. The traditional role is changing.*

## 1. Are we witnessing the end of the DBA profession?

On November 24, 2026, MSSQLTips published Daniel Calbimonte's article [Is the DBA dead?](https://www.mssqltips.com/sqlservertip/11782/is-the-dba-dead/).

I read it with great interest because it concerns the profession I have been associated with for many years. This article was inspired not only by that publication but also by conversations with my colleague Arek, in which we repeatedly discussed the future of the DBA profession, the development of artificial intelligence and the changing role of database administrators.

I therefore decided to share my own reflections, observations and experiences gathered over years of professional work and teaching.

As a SQL Server administrator, architect, Microsoft Certified Trainer since 2005 and university lecturer, I have had the opportunity to observe several generations of database technologies.

I have seen operating systems, processor architectures, disk subsystems, administration tools, programming languages and approaches to building applications change. I have observed the development of virtualization, high availability solutions, cloud computing, automation and DevOps.

Today I am observing another transformation: the development of artificial intelligence.

Every time, a similar question arose: **Will database administrators still be needed?**

In my opinion, this time too we are asking the wrong question. We should not ask whether the DBA profession will survive. We should ask what the DBA profession will look like in five or ten years.

## 2. We were supposed to become unnecessary before

Artificial intelligence is not the first technology to change how administrators work.

| Technology | Impact on DBA work |
|---|---|
| Graphical administration tools | Simplification of everyday operations |
| Virtualization | Independence from parts of the physical infrastructure |
| PowerShell | Automation of repetitive tasks |
| Cloud Computing | Transfer of some responsibility to the service provider |
| DevOps | Integration of administration with software development |
| Infrastructure as Code | Declarative infrastructure management |
| Artificial Intelligence | Automation of parts of analysis, diagnosis and solution development |
| AI Agents | Ability to perform multi-step tasks autonomously |

Each of these technologies reduced demand for certain manual activities. At the same time, each created new problems, new duties and new areas of responsibility.

Virtualization did not eliminate administrators. The cloud did not eliminate administrators. Automation did not eliminate them either.

What changed were the skills required of people in this profession. I believe artificial intelligence will accelerate this process, although the scale of change may be greater than with earlier technologies.

## 3. From server administrator to data platform engineer

In the traditional working model, a SQL Server administrator was primarily responsible for installing and configuring instances, performing backups, restoring databases, managing indexes and statistics, monitoring performance, permissions, updates and troubleshooting production problems.

All these tasks remain important. However, more and more of them can be performed automatically, and some can be carried out by the provider of a managed database service.

Today's administrator increasingly needs to understand application architecture, ORM mechanisms, authentication protocols, distributed systems, containerization, CI/CD processes and the security of the entire environment.

Knowing SQL Server is no longer sufficient. We need to understand its place in the organization's entire IT ecosystem.

| Model | Primary area of responsibility |
|---|---|
| Traditional DBA | Administration of instances and databases |
| Automation DBA | Automation of administrative processes |
| Database Reliability Engineer | Data platform reliability and observability |
| Database Platform Engineer | Building and maintaining database platforms |
| Database Architect | Designing architecture and data strategy |
| AI-Augmented Database Engineer | Using AI in management, diagnosis and design |

This is not a formal job classification or a mandatory career path. It is my way of presenting the changes I observe in the industry.

## 4. AI can write a script. Does it know when not to run it?

Generating a T-SQL script is no longer a major challenge. Just ask an AI model to prepare a script that rebuilds indexes in a database.

One possible answer is:

```sql
ALTER INDEX ALL
ON dbo.LargeTable
REBUILD;
```

A technically valid statement. But is it appropriate?

Imagine a production SQL Server environment in which a single database is 40 TB.

Before executing such a statement, have we checked:

- the sizes of indexes and individual partitions,
- available space in the transaction log,
- disk subsystem throughput,
- the impact of the operation on active transactions,
- TempDB availability,
- the maintenance window,
- the impact on replication or high availability mechanisms,
- the consequences of interrupting the operation,
- the actual need to rebuild the indexes?

Is rebuilding the index even a solution to the problem we are trying to solve?

In the environments I work with, we operate on tens of terabytes of data, billions of records and thousands of indexes. At that scale, syntactic correctness is only a small part of the problem.

An AI model can help analyze all of these aspects if we provide appropriate context, metrics and constraints. That does not mean it automatically acquires complete knowledge of the production environment.

**The value of an experienced administrator lies not just in the ability to write a statement, but also in the ability to decide whether that statement should be executed.**

## 5. Backup is not a disaster recovery strategy

AI can prepare the following statement without much difficulty:

```sql
BACKUP DATABASE [ProductionDB]
TO DISK = N'X:\Backup\ProductionDB.bak'
WITH COMPRESSION, CHECKSUM, STATS = 5;
```

It can also generate a backup schedule, a database restore script or a solution for monitoring backup success.

But a disaster recovery strategy does not end with executing a BACKUP statement. That is only the beginning.

| Area | Question we must answer |
|---|---|
| RPO | How much data can the organization afford to lose? |
| RTO | How long can the system remain unavailable? |
| Recovery | How long does restoring the database actually take? |
| Security | Are backups protected against unauthorized access and ransomware? |
| Dependencies | Will applications and integrations work after the database is restored? |
| Testing | When was the last full recovery test performed? |
| Business Continuity | In what order should systems be restored? |

For multi-terabyte databases, recovery time may be one of the most important design parameters.

I am not interested solely in knowing that the backup finished with status SUCCESS. I am interested in the ability to restore the organization's operations within the required time.

AI can assist with preparing and performing recovery tests. It can analyze their results and identify weaknesses. However, the organization must determine the acceptable risk, provide appropriate resources and verify the effectiveness of the entire strategy.

**Backup is a technical operation. Disaster recovery is an organization's ability to restore the operation of its systems.**

## 6. Database High Availability does not mean Application High Availability

We can build a properly functioning Failover Cluster Instance, configure Availability Groups, redundant network connections and appropriate disk infrastructure. We can complete a successful failover.

SQL Server will be available. But will the application also be available?

What happens to active connections during failover? Does the application have an appropriate retry strategy? Could retrying the transaction cause a business operation to be executed twice?

How will the connection pool behave? Are application dependencies, DNS and authentication infrastructure prepared for a failure? Will an application using Entity Framework Core handle transient errors correctly?

This is why I am interested in topics at the intersection of administration, architecture and programming. An administrator who understands only SQL Server mechanisms sees just one part of the entire system.

**SQL Server can be highly available while the application is not.**

I see the future of the DBA profession partly in the ability to look at system availability from the perspective of the entire business service.

## 7. AI as an engineer's tool

I am not opposed to artificial intelligence. Quite the contrary.

I use it both in database-related work and in software development, documentation, testing and architecture design.

I see enormous value in AI for analyzing query execution plans, interpreting Wait Statistics, analyzing Query Store data, generating diagnostic scripts, creating regression tests, analyzing source code, preparing failure scenarios, creating technical documentation, analyzing security configurations and designing alternative architectural solutions.

However, using AI should not mean accepting its answers unconditionally.

In engineering work we still need hypotheses, experiments, measurements, analysis of results and the ability to repeat tests.

Generated code is not proof of correctness. A generated recommendation is not proof of its effectiveness. Generated documentation is not proof that the mechanism it describes actually works.

**AI can accelerate the engineering process, but it should not replace the verification process.**

## 8. From an administrator using AI to an administrator managing AI

Today many people use artificial intelligence as a conversational tool. We ask questions, generate code and analyze results.

The next stage is AI agents that can use tools, execute queries, analyze telemetry and take actions within defined permissions.

I imagine an environment in which an AI agent:

1. Detects a degradation in query performance.
2. Retrieves data from Query Store.
3. Compares historical execution plans.
4. Analyzes Wait Statistics.
5. Prepares a hypothesis about the cause of the problem.
6. Proposes a solution.
7. Verifies it in a test environment.
8. Presents the results and potential risks.
9. Passes the recommendation to an administrator for approval.

Do all these operations need to be performed manually by a human? No.

Should the agent have unrestricted access to the production environment? No, either.

This model introduces new responsibilities: Least Privilege, Separation of Duties, Human-in-the-loop, auditing operations, protecting data sent to models, cost control, limiting the scope of changes, managing agent identities and protection against Prompt Injection.

In my opinion, managing AI agents operating within data platforms may become one of the future specializations of administrators. Someone will have to design controls that enable automation without unacceptable risk.

## 9. The cloud does not eliminate responsibility

Services such as Azure SQL Database change the scope of an administrator's responsibilities. The provider may take responsibility for hardware, system updates, some maintenance operations, automatic backups and high availability mechanisms.

However, data model design, query optimization, logical security, cost management, data classification, application integration, the data lifecycle, regulatory compliance and recovery strategy still need attention.

Moving a database to the cloud does not automatically solve every problem.

A poorly designed query will remain a poorly designed query. An inefficient application will remain inefficient. Incorrectly configured permissions will still create a risk.

What does change is the shared responsibility model. Instead of managing a physical server, we increasingly manage a service, its configuration, behavior and costs.

## 10. What does the labor market actually say?

Daniel Calbimonte's article refers to projections from the U.S. Bureau of Labor Statistics.

It is worth distinguishing employment growth over the entire projection period from annual growth. In the BLS projection for 2025–2035, employment of database administrators and architects combined is expected to grow by about 4% over the decade, not by 4% each year.

| Occupational group | Projected employment change 2025–2035 |
|---|---:|
| Database Administrators | About 0% |
| Database Architects | About +9% |
| Database Administrators and Architects | About +4% |

These data concern the U.S. labor market. They cannot be applied directly to Poland or treated as a guarantee of future employment. They also do not demonstrate that AI is the direct cause of the observed changes.

They do, however, indicate an interesting direction: projected demand for architecture skills is growing faster than demand for traditional database administration.

Source: [U.S. Bureau of Labor Statistics – Database Administrators and Architects](https://www.bls.gov/ooh/computer-and-information-technology/database-administrators.htm).

## 11. The greatest threat that receives too little attention

As a lecturer and trainer, I note one other problem. What will happen to the development of junior administrators?

In the traditional model, a junior DBA started with simple tasks. They learned to perform backups, restore databases, configure permissions, analyze logs, create scripts and diagnose basic problems.

They gradually gained experience. They made mistakes in lab environments. They observed system behavior. Over time, they began to understand why individual mechanisms work the way they do.

Today, artificial intelligence can perform many of these activities on their behalf.

And this is where a paradox arises.

**If AI takes over junior DBA tasks, how will future administrators gain the experience required to work at senior DBA level?**

Who in ten years' time will verify the recommendations generated by artificial intelligence?

We cannot expect experienced specialists to emerge without going through the process of gaining experience.

That is why I believe we must also change how we teach. We should not forbid students from using AI. We should teach them:

- to ask the right questions,
- to understand internal mechanisms,
- to critically analyze answers,
- to prepare experiments,
- to measure performance,
- to verify hypotheses,
- to identify incorrect assumptions,
- to anticipate the consequences of changes.

It is not enough for students to be able to generate a working script. They should also be able to explain why it works, when it will stop working and what side effects it may have.

**We must teach understanding of technology, not just how to use it.**

## 12. How am I preparing for the future myself?

In recent years I have increasingly moved beyond the traditional duties of a SQL Server administrator. I develop my own projects that connect different areas of IT.

| Project | Area of development |
|---|---|
| SQLManiak.SemanticSearch | Embeddings, semantic search, hybrid search, local AI models |
| SQLManiak.DBAMonitor | Automation, monitoring, diagnosis and observability |
| SQLManiak.ChatArchive | Data architecture, archiving, REST API and API Gateway |
| SQLManiak.SecretStore | Security Engineering, DPAPI, access control |
| InvoiceOps | .NET, Entity Framework Core, system design and integrations |
| EF Core through the eyes of a DBA | Collaboration between the application and database worlds |
| Inside Kerberos | Authentication, delegation and security architecture |

I do not list these projects because every administrator must become a programmer, AI specialist or cybersecurity expert. I list them because they illustrate my own direction of development.

SQL Server remains the foundation of my professional work. I am expanding my skills with technologies that allow me to better understand the environment surrounding the database platform.

I am not trying to compete with artificial intelligence in the speed of generating code. I use it to build solutions that previously would have required significantly more effort. My experience allows me to evaluate those solutions, design tests and identify potential problems.

## 13. What skills will the DBA of the future need?

If I were preparing a development program for database administrators for the next few years today, I would divide it into eight areas.

| Area | Skills |
|---|---|
| Database Internals | Storage Engine, Query Optimizer, transactions, locks, isolation |
| Performance Engineering | Execution Plans, Query Store, Wait Statistics, benchmarking |
| Reliability Engineering | HA/DR, RPO/RTO, observability, incident management |
| Automation | PowerShell, Python, Git, CI/CD, Infrastructure as Code |
| Application Engineering | .NET, ORM, API, connection pooling, distributed transactions |
| Security Engineering | Kerberos, TLS, IAM, Least Privilege, auditing |
| Cloud & Platform Engineering | Managed services, containerization, costs, hybrid architecture |
| AI Engineering | LLM, embeddings, RAG, AI Agents, AI evaluation and security |

This does not mean that every administrator must become an expert in all these fields. However, I believe that deep database specialization combined with understanding adjacent areas will become increasingly valuable.

The fundamentals of databases do not cease to matter just because artificial intelligence has appeared. On the contrary, they form the basis for evaluating the quality of its recommendations.

## 14. Will artificial intelligence reduce the number of administrators?

It is possible. I do not intend to claim that every existing DBA position will be preserved.

Automation can enable organizations to maintain more instances with fewer administrators. Tasks that previously took several hours can be completed in a few minutes.

Some positions may disappear, others may be combined, and still others may change their scope of responsibility.

At the same time, organizations will have to manage the growing complexity of environments, new data platforms, integrations, AI models and related threats.

We do not know today what the final balance of these changes will be.

I believe, however, that the greatest risk concerns positions whose scope is limited to repetitive, well-defined activities.

So rather than wondering whether AI will replace the administrator, I prefer to consider how to use AI to become a more effective engineer.

## 15. Summary

Is the DBA dead? My answer is no.

However, the traditional model of an administrator whose job consists primarily of manually performing repetitive operations is gradually becoming less important.

I see the future of the profession in combining deep technical knowledge, production experience, automation, system architecture, security, an understanding of business needs and responsible use of artificial intelligence.

I am not interested in defending the traditional working model just because I have known it for many years. I am interested in continuing to develop.

Artificial intelligence is another technology I want to learn and use consciously.

After many years of working with SQL Server, I still find topics I need to learn, problems I have never solved before, and mechanisms that can surprise me. To me, that is one of the greatest values of this profession.

I am not afraid of technology that can write a script faster than I can.

I am more afraid of a world in which people execute generated scripts without understanding their consequences.

**The future of database administration is not about choosing between humans and artificial intelligence. It is about combining human experience, automation and AI to build more reliable, secure and resilient data platforms.**

**The DBA is not dead. The role is evolving. And so should we.**

## Questions for discussion

- What will the work of a database administrator look like in 2035?
- Would you entrust an AI agent with independently managing production SQL Server?
- How will we educate future administrators if AI takes over most of the tasks currently performed by juniors?
- Does the term Database Engineer better describe the contemporary scope of responsibility than DBA?

## Sources and additional materials

1. Daniel Calbimonte, [Is the DBA dead?](https://www.mssqltips.com/sqlservertip/11782/is-the-dba-dead/), MSSQLTips.
2. [U.S. Bureau of Labor Statistics – Database Administrators and Architects](https://www.bls.gov/ooh/computer-and-information-technology/database-administrators.htm).
3. [U.S. Bureau of Labor Statistics – Occupational Projections and Worker Characteristics](https://www.bls.gov/emp/tables/occupational-projections-and-characteristics.htm).
4. [SQLManiak – GitHub projects](https://github.com/marcinpytlik).

*Marcin Pytlik – SQLManiak*
