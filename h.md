# Job performance investigation: agent brief

Dec 23, 2026

## Instructions to the agent

Your job is to find new insights and links that help explain why production jobs slow down or behave unusually. A local SQL database holds about ten years of job runs, trade counts, host names and process mappings. **Work with the last five years by default.** Older results are likely to be skewed. There is also a working path from release to Jira ticket to Git commit to code, and an earlier report that links tickets to slow jobs.

### How to use this brief

These are independent suggestions. They were written without looking at the code, the data or the earlier findings, so do not take them at face value.

- **Add to what exists.** The team has already done a lot of this work, and linking releases and Jira tickets to slowdowns has proven very meaningful. Do not redo it or overrule it from here.
- **Trust the evidence in front of you.** Where this brief disagrees with the code, the data or the team’s notes, they win.
- **Test before you report.** Each idea is worth checking, and becomes a finding only once the data supports it.
- **Skip what is already covered.** If the team has answered a question below, note the answer and move on.

### Ideas most worth your time

1. **Build on the Jira and release links.** They are the strongest lead so far. Use the ideas here mainly for slowdowns the links do not explain.
2. **Keep the Friday to Monday comparison.** It has worked well for finding release regressions. A second check against earlier Mondays can add confidence.
3. **Look at what else was running.** Start time, end time and host name let you rebuild this for every server.
4. **Look for more jobs that load too much.** One job loaded 27 million trades and kept about 270. Others may follow the same pattern.
5. **Check for a job change before calling something a spike.** A new, moved or split job can shift work without anything getting slower.
6. **Find where each delay began.** A slow 8 am job may be the reason a noon job is slow.
7. **Test whether the calculation manager slows through the week.** It runs all day and is reset only on Saturdays.
8. **Use the Toronto to New Jersey flip as an experiment.** It may show which jobs depend on the slower New Jersey NAS drive.
9. **Start saving Distribution summaries now.** Its one-week history cannot be recovered later.
10. **Ask for Grafana access.** API access has not been set up or tested. The Grafana section lists what to request.

### Rules

- Do not connect to production. Never log in to production servers, run commands on them or test anything there. Work from the local database, the local repositories and exports, and whatever the team hands over.
- Do not assume log files are available. Ask for a specific log only when nothing else can answer the question.
- Never run an unfiltered query on Distribution. Follow the limits in the Distribution section.
- Do not rely on database monitoring reports or query execution statistics. They are not available.
- Use the queries the team has already provided. This brief describes the data needed, not how to query it. If no existing query fits, ask before writing a new one.
- Report what you ruled out as well as what you found.
- Exported configuration may contain passwords. Never copy them into reports, commits or prompts.

## Links to look for, drawn from real incidents elsewhere

The team has already found one non-obvious link: clock changes in one region slowing jobs in another. These are more of that kind. Each comes from a documented problem at another organization, followed by the matching link to test here. None is known to apply to this system.

### Links to try first

| Compare this | With this | Time gap to test |
| --- | --- | --- |
| Number of different funds, entities or settlement systems active that day | Sudden steps or failures | Same day to two weeks later |
| End of a job that touches most of a table, such as archiving | The next job to use that table, whichever it is | Minutes to hours |
| Clock time | Whichever job happens to be running then | None |
| Two jobs using the same NAS folder | Slower file handling in one while the other runs | None |
| Work done by the calculation manager since Saturday | Speed of the same report | Within the week |
| How quiet the days before were | Speed on the first busy day | One day |
| Size of an input file | Run time, each time the file doubles | None |
| Same job in New Jersey and Toronto | Gap between them before and after each release | From the release date |
| Clock-change Sundays | Jobs that ran twice, not at all, or an hour off | That day |
| Number of processes on the message server | Speed of jobs that send many messages | From the day a process is added |

### 1. A count crossed a hidden limit, and it failed a week later

**Elsewhere:** The Australian exchange’s settlement batch [failed on 20 December 2024](https://www.rba.gov.au/payments-and-infrastructure/financial-market-infrastructure/clearing-and-settlement-facilities/assessments/2024-2025/march/key-developments.html). One participant had left a week earlier. That took the total below a threshold, and the program set aside much less memory. Nothing broke until a day when more participants than that had to settle. The faulty logic dated from 2014.

**Link to test here:** Count the distinct funds, entities and settlement system IDs each job handles per day. Look for steps after the count crosses a level in *either* direction, including when something is removed. Search the C++ code for fixed sizes and thresholds near those numbers.

### 2. A bulk job made unrelated jobs slow

**Elsewhere:** At GitLab, a job on the first of the month updated nearly every row in one table. The database then [chose poor ways to run other queries](https://gitlab.com/gitlab-com/gl-infra/production/-/issues/3101) on that table, and they timed out. Nothing had been deployed. In another case, the [first query after a batch job took 89 seconds](https://blog.dalibo.com/2026/01/12/under-estimated-mergejoin.html), and the next one took under a millisecond.

**Link to test here:** List jobs that touch most of a table: archiving, month-end, reloads and mass corrections. Then check whichever job uses that table next. If the slow job changes but always comes straight after the same bulk job, the bulk job is the cause.

### 3. A hidden task at a fixed time slowed whatever was late

**Elsewhere:** A company’s overnight data load usually finished by 9 am. On nights it ran late, it became [far slower than the delay explained](https://www.computerworld.com/article/3536650/mystery-solved.html). A backup inside the network storage started after 9 am. The server team could not see it.

**Link to test here:** The NAS drive may have its own backup or snapshot times that never appear in Control-M. Plot slowdown by clock time for all jobs that use files. Look for a job that is fine when it finishes before a certain time and much slower when it runs past it.

### 4. One job listing a folder slowed another job writing to it

**Elsewhere:** Red Hat documents this [on RHEL 7 with network drives](https://access.redhat.com/node/3226681). With tens or hundreds of thousands of files in a folder, one process repeatedly listing it made another wait several seconds to open a file.

**Link to test here:** This closely matches the inbound and outbound folders. Find jobs that watch or list a folder while others write to it. Check whether the writer slows as the file count grows, and whether New Jersey suffers more.

### 5. A weekly restart hid a growing problem

**Elsewhere:** LinkedIn released one service about weekly, so its memory problem [showed only when a release was skipped](https://engineering.linkedin.com/blog/2021/taming-memory-fragmentation-in-venice-with-jemalloc). It was not a leak. The standard Linux memory manager was leaving gaps it could not give back.

**Link to test here:** The calculation manager is also reset weekly. Compare Thursday and Friday reports in heavy weeks and light weeks. If heavy weeks end slower, the Saturday reset is covering the same kind of problem.

### 6. The backup site’s leftovers changed what the main site did

**Elsewhere:** In January 2023 the New York Stock Exchange [left its recovery system running](https://www.sec.gov/files/litigation/admin/2026/34-104934.pdf) after maintenance. It sent out empty quotes. The main system saw them, assumed the opening auctions had already run and skipped them for 2,824 securities.

**Link to test here:** With both sites live, look for jobs that check whether work is “already done”. Around the flip, look for runs that were unusually short or missing, and for records whose odd or even SID shows the other site created them.

### 7. A quiet spell made the next busy day worse

**Elsewhere:** Slack failed on the [first working day of 2021](https://slack.engineering/slacks-outage-on-january-4th-2021/). It went from its quietest time of the year to one of its busiest overnight, and stored data had gone stale.

**Link to test here:** Compare two equally busy days, one after normal trading and one after a long weekend. If the second is slower at the same volume, the quiet spell matters, not only the backlog. 4 January 2027 is the next good example.

### 8. Run time grew faster than the data

**Elsewhere:** Loading in a well-known game took six minutes because its C++ code [compared every new item with every earlier one](https://nee.lv/2021/02/28/How-I-cut-GTA-Online-loading-times-by-70/), and repeatedly measured the same long text. The file held about 63,000 entries. Fixing both cut the time by 69%.

**Link to test here:** For each job, check what happens when its input doubles. If run time doubles, that is normal. If it rises about four times, look for a loop inside a loop. A modest rise in trades could then explain a large slowdown.

### 9. Adding a process slowed all the others

**Elsewhere:** Amazon added a few servers to a service where [every server kept a connection to every other](https://aws.amazon.com/message/11201/). That pushed all of them over a system limit. At Nasdaq in 2013, one exchange [connecting and disconnecting more than 20 times](https://www.itnews.com.au/news/backup-bug-caused-nasdaq-outage-355221) helped overload a shared system.

**Link to test here:** Track how many processes register with the message server over time. Look for steps in message-heavy jobs on the date a process was added, or when one reconnects repeatedly. The slow job may have no direct link to the new process.

### 10. One server was left behind by a release

**Elsewhere:** Knight Capital put new code on [seven of eight servers](https://www.theregister.com/2013/10/23/lone_sysadmin_caused_462_meeellion_wall_street_crash/) in 2012. The eighth still ran old code, which a reused setting switched back on.

**Link to test here:** Compare the same job in New Jersey and Toronto around each release. If the gap between the sites changes on the release date, one may have different code or settings. Check for old flags given a new meaning.

### 11. Working across the distance, not just running there

**Elsewhere:** After GitHub switched its main database to the other coast in 2018, applications left behind [could not cope with the round trip](https://blog.github.com/news-insights/company-news/oct21-post-incident-analysis/) on most calls. Each site also held changes the other lacked.

**Link to test here:** Look for jobs that run at one site but use the database or files of the other. These may exist all the time, not only in the flip week. The exported configuration should show them.

### 12. Clock changes that broke the schedule itself

**Elsewhere:** Some versions of one commercial scheduler [ran jobs twice, or not at all](https://knowledge.broadcom.com/external/article/129487/dst-jobs-executing-twice-at-turnover-or.html), at the spring clock change. An Oracle finance product stores London start times in UTC, so jobs [shift by an hour](https://docs.oracle.com/en/industries/financial-services/ofs-analytical-applications/profitability-management-cloud/26b/pftug/appendix-understanding-batch-job-scheduling-daylight-saving-time-dst.html) when clocks change.

**Link to test here:** This extends the clock-change finding the team already has. On each change date, count duplicate and missing runs. For the weeks after, check whether files from other regions or vendors arrive an hour earlier or later relative to the jobs that read them.

### 13. Running out of ID numbers

**Elsewhere:** Basecamp was stuck in read-only mode for almost five hours in 2018 when an ID column [reached its limit of 2,147,483,647](https://signalvnoise.com/svn3/update-on-basecamp-3-being-stuck-in-read-only-as-of-nov-8-922am-cst/).

**Link to test here:** This is a risk more than a cause of slowness. With odd and even counters, each site can use only half the numbers. Compare the highest SID at each site with the limit of its column type.

## How the system fits together

Where a job runs, and which shared process it depends on, matters as much as its own code. This is the layout as described by the team. Confirm the details before relying on them.

| Part | What it does | Why it matters for slowdowns |
| --- | --- | --- |
| Hub | Takes most trader activity from the GUI, typically but not always | Busy in trading hours |
| Relay | Runs the batch jobs | Most jobs under study are here |
| Site pairs | New Jersey and Toronto each have a hub and a relay | Gives four places to compare, not two |
| Message server | Processes register with it, which shows how they connect. Mostly C++. | A map of real connections, and a shared dependency |
| Calculation manager | Core process that runs many reports. On all day, reset only on Saturdays. | Reports share one process and may affect each other |
| NAS drive | Holds inbound and outbound files for the scheduler | Slower in New Jersey, faster in Toronto |
| Log directory | Where core services typically write logs | One of many log locations |
| Distribution | Keeps the New Jersey and Toronto databases in step | Carries one site’s load to the other |

**What the team has told us**

| Topic | Answer | What it means here |
| --- | --- | --- |
| Operating system | Linux, RHEL 7 | Useful background for causes. The servers cannot be inspected directly. |
| Servers | All physical | A host name should mean one real machine |
| Restart | Global, every Saturday | Every server has been up the same time, so uptime cannot be compared between servers |
| Scheduler | Control-M. It does not run overlapping copies of a job. | A long run delays the next one instead of overlapping it |
| Run times | Stored in Eastern time | Convert before analysis. Only two nights a year need care. |
| Run duration | As far as the team knows, it excludes time waiting for a lock, file or another job | Look for waiting in late starts and gaps, not only in duration |
| Sites | New Jersey and Toronto are hot-hot, both live | A job may use the database at either site |
| SID | Toronto uses even numbers, New Jersey uses odd | Site activity can be read from trade history |
| Trade count | Includes amendments and cancellations | It already measures activity, not only new trades |
| Configuration, schedules, stored procedures | Recently exported to a local folder, beside the C++, server, Java and database repositories | Treat the export as current. It does not show past settings. |
| Archiving and purging | Run by a job | Its own run history gives the dates |
| Patches, server changes, restarts | No records available | Do not ask. Infer them from the job history. |

### Hub and relay

Label every host with its site and its role, so each run belongs to one of four groups. Then compare:

- **Slow on both relays:** more likely software or data than a server.
- **Slow on one relay only:** more likely that server, its NAS drive or its site.
- **Batch slow during trading hours:** trader activity on the hub may be reaching the relay through the database, the network or messages. Compare the same job on a market holiday.
- **Exceptions:** list batch jobs that ran on a hub, and GUI activity that landed on a relay. Since the split is typical and not strict, these cases may explain odd days.
- **Hub to relay delay:** if the relay receives changes from the hub, a delay there could make a batch job wait or read old data.

### Calculation manager

Many reports run inside this one process, so a slow report may be caused by another report, not by its own work.

- **Does it slow through the week?** Compare report times with how much work the process has done since Saturday, not only with the day of the week. `wear_effect` does this. If it slows, look at memory growth, caches and connections that are never released.
- **Do reports crowd each other?** Count reports running at the same time inside the process, not only on the host. Use `add_neighbours` with `by="process"`.
- **Do reports queue?** If it handles a fixed number at once, extra reports wait. The wait may be counted as run time.
- **What does Monday look like?** After the Saturday reset, the first reports may be slow while data loads into memory again.
- **Which report is the heavy one?** List the reports running just before each slow one. The same name appearing often is a lead.
- **Restarts:** any reset outside Saturday is a useful natural test.

### Message server

The registrations show which processes are connected, so they can confirm a suspected link between jobs or reveal one nobody noted.

- Find out whether past registrations are kept. If so, ask the team for an export. If only the current state exists, one copy taken outside trading hours is enough to start.
- Compare the connections with the known job groups and with the pairs from `find_links`. Agreement makes a link much stronger.
- Look for processes that register again midweek. That usually means a restart or a lost connection.
- Look for many processes connected to one. A slow process there could hold up the others.
- Expect gaps. This covers mostly C++, so Java services and shell scripts may be missing.

### Control-M

The schedule export can answer several questions before any statistics are needed. Read it first.

- **Known dependencies:** a job can be set to [wait for events from other jobs](https://documents.bmc.com/supportu/9.0.21/en-US/Documentation/Job_prerequisites.htm). List these, and keep the timing analysis for links that are not defined there.
- **Hidden waiting:** the same settings include locks and shared resource limits. Two unrelated jobs that need the same lock will hold each other up, and the wait appears only as a late start.
- **Host changes:** a job can be assigned to [one host or a group of hosts](https://controlm.uconn.edu/help/CTMHelp/en-US/Documentation/Creating_a_Job.htm). A group may explain why a job sometimes runs elsewhere.
- **Repeating jobs:** the gap before the next run can be counted [from the start, the end or a fixed target time](https://documents.bmc.com/supportu/9.0.19/help/Main_help/en-US/3818.htm). If it counts from the end, slower runs also mean fewer runs that day. Compare runs per day as well as run time.

### Server questions, without connecting to production

There is no access to the production servers, so treat server causes as something to infer from the job history. That is often enough to say which server or site is involved, though not always why.

| Question | What the local data can show |
| --- | --- |
| Was the server under pressure? | Unrelated jobs on the same host slowed at the same time |
| Did a patch or hardware change matter? | Many jobs on one host changed speed on the same day |
| Was a restart missed or added? | The weekly pattern breaks, or all jobs on a host have a gap at the same time |
| Is the New Jersey NAS drive the cause? | Jobs that use files slowed in the flip week, and jobs that only use the database did not |
| Is the calculation manager wearing down? | The same report gets slower as the process does more work after Saturday |
| Do server clocks disagree? | A job appears to start before the job that triggers it has finished, always between the same two hosts |

If a finding depends on a server detail the data cannot show, say so and move on. If Grafana access is granted, check there.

Three possible causes to keep in mind for RHEL 7:

- **NAS settings may matter as much as distance.** If the drive uses NFS, the `noac` setting carries [a significant performance penalty](https://manpages.debian.org/bookworm/nfs-common/nfs.5.en.html). Check the exported configuration for a difference between the sites.
- **Memory growth is not always a leak.** Programs with many threads can [use much more memory on newer RHEL versions](https://access.redhat.com/node/61778) because of how memory is divided between threads. This may apply to the calculation manager if it is C++.
- **Operating system changes may explain steps.** RHEL 7 [left full maintenance on 30 June 2024](https://redhat.com/en/technologies/linux-platforms/enterprise-linux/rhel-7-end-of-maintenance). Look for hosts whose jobs all changed around then, or new host names that may be upgraded servers.

### Logs and files

There are many log files in many folders, and they will not all be provided. Work from the database first, then ask narrowly.

- Core services typically log to the log directory. Scheduler inbound and outbound files are typically on the NAS drive.
- A good request names one service, one date, a one-hour window and the question it will answer. Ask for a normal day as well, for comparison.
- File names, sizes and dates often answer the question without opening the file.
- If a log is not available, say what remains uncertain and carry on.

## Causes that are easy to confuse

The weekly cycle makes several causes happen at the same moment, so a simple before-and-after comparison cannot separate them. Three sets of causes overlap this way.

| Causes that move together | Why it misleads | How to separate them |
| --- | --- | --- |
| Release, restart, weekend backlog | Every Saturday release also comes with a restart. A slow Monday could come from either. | Compare release Saturdays with Saturdays that had a restart and no release. December change freezes are a good source, if you have them. |
| Day of week, time since restart | With a restart every Saturday, Monday always means about two days up and Thursday about five. The Monday and Thursday difference already found could be either cause. | The restart is global, so servers cannot be compared with each other. Use the Tuesday after a long weekend: it is the first business day, but the servers have been up three days. Also compare light and heavy weeks. |
| Season, daylight saving, market calendar | March brings clock changes, quarter-end and Easter close together. | Use the four clock states in the Calendar section. A true clock effect appears in both spring and autumn. |

### Ways to add confidence

**Add a second check to Friday to Monday.** This comparison has worked well on this system, so keep it as the first pass. A test on made-up data shows where a second check could help. Releases had no effect in that data, but Mondays had 19% more trades than Fridays and a 12% cold-start penalty. Friday to Monday flagged a slowdown above 20% in 55% of cases. Comparing each Monday with the previous eight, adjusted for volume, flagged 5%. Real rates will differ.

**Use a base rate when a Jira match is in doubt.** The release and Jira links have proven very meaningful. For a borderline match, ask how often a release touches that job’s files when nothing slows down. If they change in 2% of releases, the match is strong. If they change in 60%, look for more support.

**Expect some chance matches in large searches.** Testing 500 jobs over five years of Saturdays is about 130,000 tests. A 5% threshold would flag about 6,500 with no real cause. Rank by size and persistence, then control the false discovery rate.

**Look for waiting outside the run time.** The team believes recorded durations exclude waiting for locks, files or other jobs. If so, a job held up by another will start late but not look slow, so track start delay as well as duration. Check one case to be sure. If duration is simply end time minus start time, any wait inside the run is included.

### Gaps in the Jira and Git path

Check these before recording “no code cause found”:

- Shared libraries and header files that the job uses but does not own
- Configuration, start-date flags and schedules. The team has exported these locally, but an export has no history. Commit it to a local Git repository now, then compare each new export with the last.
- Stored procedures and schema scripts, which are in the same local export
- Code released switched off, then enabled weeks later by a flag
- Emergency fixes deployed on a weekday, and rollbacks
- Commits with no ticket number, and merge commits that hide the real author date
- Compiler, Java runtime and vendor library versions
- An upstream job that changed and now sends more rows to an unchanged job

## Match the pattern to the cause

Different causes leave different shapes in five years of run times. Classify the shape first, then run the one test that decides it.

| Shape in the run times | Likely cause | Test that decides it | What would rule it out |
| --- | --- | --- | --- |
| Slow steady climb, unaffected by daily volume | Loads the full history (archived trades, old start date) | Run time follows the all-time trade count, and drops after a purge or archive | Climb stops while the trade count keeps growing |
| Climbs during the week, resets on Saturday | Memory growth, cache bloat, temporary files | Climb is steeper in weeks when more work was done | Same weekday pattern in light and heavy weeks |
| First run after restart slow, later runs normal | Cold caches, connection setup | Only the first run of the week is slow, whatever that day’s volume | Later runs that day are just as slow |
| Step up on a Monday that stays | Release or configuration change | Step exceeds those at restart-only Saturdays, and untouched jobs do not move | Untouched jobs on the same host step too |
| Several jobs on one host step together | Server, operating system or storage change | Same jobs on other hosts do not move | Step appears on all hosts at once |
| Step on a weekday | Emergency fix, flag, data load, new client | Look for a new ID, a job change or a commit around that day | Nothing else changed, and it reverses within a day |
| Two separate clusters of run times | Shared host, two code paths, or two servers | Split by host, then by what else was running | Both clusters remain within each split |
| Slow only for a few weeks in spring and autumn | Clock changes shift regional overlap | Same direction in both seasons, starting on the transition Sunday | Appears in one season only |
| Rises with volume, then jumps sharply | Queueing near capacity | Start delay and backlog rise before run time does | Trades per second falls even when nothing is waiting |
| Slower with flat trade count | More work per trade | Allocations or updates per trade rose, or amendments became a larger share | Work per trade is flat |
| Single spike | Rerun, late input, lock, maintenance | Check for a rerun, late file or incident at that time | Repeats on a schedule |
| Exactly 60 minutes longer or shorter, or negative | Local time stored without a time zone | Occurs only on clock-change dates | Occurs on other dates |

The last row is a data fault. Look for it before any daylight saving analysis, because it can create a false effect.

## Twelve connections, in priority order

Ranks 1 and 3 need no new data, and ranks 2 and 4 can start with what you already hold. The order reflects how much each could explain, how far back it reaches and how easy it is to get. It is a judgment to revise once the first results are in. Job links extend rank 4 and the site flip extends rank 1. Both have their own sections below and need no new data, so run them early.

| Rank | Connection | New data needed | Useful history | Best at explaining |
| --- | --- | --- | --- | --- |
| 1 | What else was running on the server | None | 5 years | Recurring patterns, sudden slowdowns |
| 2 | Rows loaded against rows used | Job configuration | 5 years | Gradual slowdown |
| 3 | First and last appearance of every ID | None | 5 years | Sudden steps with no release |
| 4 | Waiting time against working time | Planned schedule | 5 years for start and end times | Lateness, knock-on delays |
| 5 | Changes outside Jira and Git, inferred from the data | None | 5 years | Steps with no code cause |
| 6 | Clock states and market calendars | Public calendars | 5 years | Seasonal patterns |
| 7 | Trade mix and trade events | Trade count split by type | 5 years if stored | Slower at flat volume |
| 8 | Restart history and time since restart | None | Varies | Weekly patterns |
| 9 | Arrival time and size of input files | File listings or transfer logs | Months to years | Late starts, single spikes |
| 10 | Timings inside the application logs | Specific logs, on request | Weeks to years | Which step of a job slowed |
| 11 | Distribution update activity | Saved summaries | One week, growing once saved | Contention between sites |
| 12 | Server measurements, through Grafana if access is granted | Grafana API access | Depends on the source behind it | Confirming a server cause |

Distribution ranks 11th for explaining the past, but its capture should start first because the data expires.

## The connections in detail

### 1. What else was running on the server

- **Investigate:** For every run, which other jobs were on the same host at the same time.
- **Why it matters:** Shared CPU, memory and disk can slow a job whose own code and volume never changed.
- **Correlate with:** Volume-adjusted run time, host name, weekday and clock state.
- **Data needed:** Job, host, start and end. You have all four.
- **Approach:** Count neighbours during the job’s *expected* window, not its actual one. A slow run overlaps more jobs simply because it is slow. Then compare crowded and uncrowded runs in the same slot and month. Finally, rank individual neighbours to find the job that does the damage.
- **Expected value:** High for recurring patterns and sudden slowdowns. A neighbour that grew over years can also explain gradual slowdown.
- **Limits:** Servers are physical, but they may still share the NAS drive or the database. Work outside the job scheduler is invisible. Two jobs triggered by the same event may slow together without affecting each other.

### 2. Rows loaded against rows used

- **Investigate:** How many records each job loads compared with how many it keeps.
- **Why it matters:** One job loaded about 27 million trades and discarded 99.999%, which leaves roughly 270. Such a job slows every year without any change.
- **Correlate with:** The all-time trade count, archive size and daily volume.
- **Data needed:** Start-date flags, lookback settings and archive switches from configuration, plus row counts from job logs where they exist.
- **Approach:** Run `growth_scan` to rank jobs whose run time follows the all-time total. For the top 20, read the configuration and the load code. Search configuration for fixed dates, missing dates and very long lookbacks. Look up the archiving job, list its run dates, and check whether run times drop after each one.
- **Expected value:** Highest for gradual slowdown, and usually a cheap fix.
- **Limits:** Any steady trend resembles growth, and a single step can too. The scan finds suspects. Only the configuration or code confirms them.

### 3. First and last appearance of every ID

- **Investigate:** The first and last date for each host, job, settlement system ID, legal entity, fund and subsidiary. Add dates when a job’s runs per day or host changed.
- **Why it matters:** This gives you a business and infrastructure change log that nobody had to write down. A new settlement system or large fund can shift a job overnight.
- **Correlate with:** Steps in run time that have no matching release.
- **Data needed:** Your existing tables only.
- **Approach:** Find the earliest and latest date for each ID, then put them on one timeline. List every ID that appeared or vanished within three days of an unexplained step. Rank by the ID’s share of the job’s trades.
- **Expected value:** High for sudden steps, including those that fall midweek.
- **Limits:** Use the full history to find first dates, or every ID older than five years will look new. Renamed IDs look like one ending and another starting.

### 4. Waiting time against working time

- **Investigate:** Planned start, actual start and end, and which job’s finish triggers which job’s start.
- **Why it matters:** A job can run at normal speed and still finish late because something ahead of it slipped. It can also hold its own next run back.
- **Correlate with:** Run time, runs per day, regional windows and the lateness of the job before it.
- **Data needed:** The Control-M export, for planned times, dependencies, locks and resource limits.
- **Approach:** Read defined dependencies from Control-M first. Infer others when job B almost always starts within a minute of job A ending. Trace each late finish back along the chain to the first job that slipped. Flag runs longer than the gap to the next scheduled run.
- **Expected value:** High for knock-on delays and single-threaded jobs.
- **Limits:** Waiting inside a running job does not show. That needs application logs. The export shows the current schedule, not past ones.

### 5. Changes outside Jira and Git, inferred from the data

- **Investigate:** Dates when many jobs changed together, with no matching release or ticket.
- **Why it matters:** Server, storage and network changes often use the same weekend as releases, so a release can be blamed for something else.
- **Correlate with:** Host, site, NAS use and the release list.
- **Data needed:** The job history only. No records of patches, server changes or restarts exist.
- **Approach:** For each Saturday and weekday, count how many jobs stepped at once, by host and by site. If jobs the release never touched moved too, the cause is probably not the code. If only jobs that use the NAS drive moved, suspect storage. Mark reruns and exclude them from baselines.
- **Expected value:** High for steps with no code cause.
- **Limits:** This can show that something changed on a host or site, and when. It cannot say exactly what.

### 6. Clock states and market calendars

- **Investigate:** Which regions are on summer time, which markets are open, and which are on half days or back from a break.
- **Why it matters:** Clock changes move regional windows onto each other. Holidays remove one region’s load, then return it as a backlog.
- **Correlate with:** Run time, neighbour count and start delay in each clock state.
- **Data needed:** Past exchange calendars for each region, plus the clock states in the Calendar section.
- **Approach:** Give each day a state per region: open, closed, half day or first day back. Use days when only one region is closed to measure that region’s share of a job’s run time.
- **Expected value:** High for seasonal patterns that averages could not explain.
- **Limits:** Few days per state each year. Pool all five years and check that most of them agree.

### 7. Trade mix and trade events

- **Investigate:** Work per trade: allocations, amendments, cancellations, failed settlements, retries and backdated corrections. Also the split by settlement system, legal entity and fund.
- **Why it matters:** Two days with equal trade counts can differ widely in work. One very large fund can also dominate a job that processes funds one at a time.
- **Correlate with:** Volume-adjusted run time, which is the part trade counts do not explain.
- **Data needed:** Counts per day by settlement system, entity and fund. The trade count already includes amendments and cancellations, so split it by type if the data allows.
- **Approach:** Add each group’s share of daily trades to the volume model. Keep only the groups that improve predictions on years held back from the fit. Measure concentration as the largest fund’s share.
- **Expected value:** High for jobs that slow while volume is flat.
- **Limits:** Many groups and few days create chance matches. Amendments may overwrite the original, which hides the history.

### 8. Restart history and time since restart

- **Investigate:** How run times change between one Saturday restart and the next.
- **Why it matters:** Restarts were already found to affect memory use and larger processes. The open question is whether time since restart or day of week drives the pattern.
- **Correlate with:** Work done since Saturday, first run of the week and daily volume.
- **Data needed:** The job history only.
- **Approach:** The restart is global and weekly, so every server has the same uptime. Compare light weeks with heavy weeks instead. If jobs slow more after a heavy start to the week, wear is likely. If Tuesday after a long weekend behaves like a Monday, volume and backlog are likely.
- **Expected value:** High for weekly patterns.
- **Limits:** With no variation in restart time, the evidence is indirect. The calculation manager is the best place to test it.

### 9. Arrival time and size of input files

- **Investigate:** When each upstream file, message batch or vendor feed arrived, and how large it was. Do the same for confirmations from downstream systems.
- **Why it matters:** A late or unusually large input delays a job that did nothing wrong.
- **Correlate with:** Start delay, run time and single-day spikes.
- **Data needed:** Names, sizes and dates of inbound and outbound files on the NAS drive, transfer logs, and queue depth if kept.
- **Approach:** Compare arrival time with job start for each slow run. Check whether file size predicts run time better than trade count does.
- **Expected value:** Medium to high for spikes and late starts.
- **Limits:** Copying or archiving a file can overwrite its original date. Retention varies by feed.

### 10. Timings inside the application logs

- **Investigate:** Time spent in each step: connect, load, process, write and commit. For Java, include garbage collection pauses.
- **Why it matters:** Knowing which step slowed removes most of the possible causes at once.
- **Correlate with:** Run time before and after each step change, and the code path in the matched commit.
- **Data needed:** One service log at a time, on request. Core services typically write to the log directory.
- **Approach:** Do this only for jobs that already have a confirmed step or climb. Compare the gaps between fixed log messages in one slow run and one normal run. If no logs survive, compare log file sizes as a rough measure of work done.
- **Expected value:** High for proving how a cause works.
- **Limits:** Not every log will be provided, and they are spread over many folders. Message wording changes between releases. Logs may be kept for only weeks. New timing lines would need a code change, so recommend them rather than add them.

### 11. Distribution update activity

- **Investigate:** Update counts by process, type and origin site during slow runs.
- **Why it matters:** A burst of updates may delay synchronization or hold up a job that touches the same data.
- **Correlate with:** Slow runs from the past week, matched with a normal run of the same job.
- **Data needed:** Small time windows only, saved as summaries.
- **Approach:** Follow the Distribution section.
- **Expected value:** Unknown for past slowdowns. Potentially high for current ones, and it improves each week.
- **Limits:** One week of history and millions of rows. A backlog may be the result of a slow job, not its cause.

### 12. Server measurements

- **Investigate:** CPU, memory, swap, disk wait and network readings. Also installed package dates and boot history.
- **Why it matters:** They confirm or reject a server cause suggested by connections 1, 5 and 8.
- **Correlate with:** Neighbour count, host steps and time since restart.
- **Data needed:** Grafana, if API access is granted. Without it, rely on what the job history shows. Nothing should be collected from production servers for this.
- **Approach:** First ask what is kept and for how long. Many tools discard detail but keep hourly or daily averages for longer. Use it to test a specific claim, not to search for one.
- **Expected value:** Medium. Strong as confirmation.
- **Limits:** Averages hide short peaks, and detailed history is probably short.

## Hidden links between jobs

A slow 8 am job can slow a 12 pm job even though nothing in the schedule connects them. The team already knows many of these relationships, through dependencies, job groups and notes. Start from those. Use them to check that the methods below work, then look for links nobody has noted.

### How one job slows another

| Type of link | Example | What it looks like |
| --- | --- | --- |
| Trigger | The noon job waits for the 8 am job to finish | The noon job starts late and runs normally |
| Shared resource | The 8 am job is still running at noon | The noon job starts on time and runs slowly |
| Late or partial data | The noon job reads a table the 8 am job fills | The noon job is slow, fails, or finishes too fast |
| Backlog | The 8 am job leaves work unfinished | The noon job has more to do that day |
| Through the other site | The 8 am job writes a large update that syncs across | A job at the other site slows, on a different host |

The last type is the hardest to see, because the two jobs share neither a server nor a schedule.

### Ways to find the links

1. **Late together.** On days the first job finishes late, does the second start late or run slowly? `find_links` scores every pair and removes days when the whole system was slow.
2. **Spare time.** Measure the minutes between the first job’s finish and the second job’s start. A real link gets worse as that gap closes. `knock_on` shows this for one pair.
3. **The missing-run test.** Find days the first job failed or did not run. If the second job then waited, failed or finished very fast, the link is close to certain.
4. **Moved together.** Jobs that always change host in the same week are probably configured as a group.
5. **Same files and tables.** Search the code and configuration for shared table names, folders and file patterns. One job writes, the other reads.
6. **Changed together.** Jobs whose files often appear in the same commit or Jira ticket are likely to share something.
7. **Output feeds input.** Compare the first job’s row count with the second job’s run time. This beats comparing both with total trades.
8. **Same SIDs.** In a small Distribution window, check whether both jobs touch the same records.

Treat a pair as a strong link when a timing test (1 to 4) and a content test (5 to 8) agree.

### Avoid false links

- Two jobs can slow together because both follow trade volume. Always compare after adjusting for volume.
- If A delays B and B delays C, A will also seem to delay C. Keep the nearest link.
- Check the pair with the days shuffled by a week or two. If the link survives, it is not real.

In made-up data with 66 daily jobs and three planted links, `find_links` found all three and no others in six out of six trials. Real data will be messier.

## When a spike is really a job change

Not every jump in run time is a slowdown. A new job may be added, a start time may move, or work may be brought forward or handed to another job. The numbers then shift with no fault behind them, so check for this before looking for a cause.

| What happened | What it looks like | How to tell |
| --- | --- | --- |
| A new job takes work early, before the main run | The main job gets faster and the new one appears from nothing | The group’s total hours stay about the same |
| Work is handed to another job | One job drops and another rises the same week | The rise and the fall roughly match |
| A start time moves | Run time changes with no release | The change begins on the day the start time moved |
| A new job lands beside an old one | The old job slows and its own code is unchanged | The slowdown begins with the new job’s first run, on the same host or process |
| A job is split or merged | One series ends and others begin | Runs and rows add up across the old and new names |
| A job runs more or less often | Each run gets shorter or longer | Weekly total is flat |

**How to check**

1. List every new, stopped and moved job from the last five years. `job_changes` does this and shows each group’s weekly hours before and after.
2. Use the known job groups and dependencies. Judge a change by the total for the group, not one job.
3. Mark these dates on every chart, beside releases and restarts.
4. Restart the baseline at each change. An average that spans one mixes two different jobs.
5. Ask the team before reporting a spike that starts within a week of a job change. They may already know the reason.

Report these as “work moved”, not as a slowdown or an improvement.

## Weekly view

Show each week from Saturday to Friday, one row per job in order of usual start time. Each cell holds minutes late. The last column names the job where the delay began, so one bad job is not reported as ten.

Example with made-up numbers:

| Job | Usual start | Sat | Sun | Mon | Tue | Wed | Thu | Fri | Delay began at |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Trade load | 08:00 |  |  | 55 |  |  | 90 |  | Itself |
| Position build | 12:00 |  |  | 20 |  |  | 45 |  | Trade load |
| Settlement extract | 13:00 |  |  | 15 |  |  | 40 |  | Trade load |
| Price check | 15:00 |  |  |  | 25 |  |  |  | Itself |

Here the trade load caused 265 of the 290 late minutes. Fixing it matters more than anything done to the noon job.

**What to add to each week**

- **Markers:** release, restart, clock change, market holiday, site flip and incident.
- **Spare time:** minutes between linked jobs, compared with four weeks ago. A gap that shrinks every week predicts a collision before it happens.
- **Host changes:** any job that ran somewhere new.
- **Missing runs and too-fast runs:** shown as their own mark, since they never appear as late.
- **Short jobs:** one weekly total per job, not one row per run.

**How to read it**

- A full column means a system-wide day. Look at the server, the network or volume first.
- A full row means one job has a lasting problem.
- A diagonal, with each job later than the one above, means a chain. Go to the top of it.
- The same shape every week means a schedule problem, not an incident.

Compare each week with the same week type: release weeks with release weeks, and holiday weeks with holiday weeks. `weekly_view` produces both the grid and the ranking of where delays began.

## Short jobs that run often

A job that takes 20 seconds never looks like a problem. If it runs every minute and slows by 6 seconds, that adds 2.4 hours of work a day, or 12 hours over five days. Judge these jobs by weekly total, not by run.

- **Weekly total:** runs multiplied by average seconds. Split any change into “each run got slower” and “it ran more often”, because the causes and fixes differ.
- **How full the schedule is:** average run time divided by the time between starts. As it nears 100%, the job has no slack. Control-M does not overlap runs, so they start later or happen less often.
- **Fixed cost per run:** logging in, starting Java and reading settings may take most of a short run. Running half as often can then save nearly half the time.
- **Empty runs:** count the runs that found nothing to do. If most are empty, trigger the job when work arrives.
- **Effect on others:** many short jobs together can fill a server that no single job appears to use. The neighbour count already includes them.
- **Early warning:** a one-second delay added to every login is invisible in a two-hour job and obvious in a five-second one. If all short jobs on a host slow by the same number of seconds, suspect login, name lookup or the network.

If times are stored in whole seconds, a two-second job cannot be measured one run at a time. Use weekly averages. `short_jobs` ranks these jobs by extra minutes a week and gives the split.

## The Toronto to New Jersey flip

The disaster recovery week, when jobs ran in New Jersey instead of Toronto, is the best natural experiment you have. The same jobs and code ran at a different site for about a week, then came back. The New Jersey NAS drive, which holds inbound and outbound files, is known to be slower than Toronto’s. Queries are also reported to be slower there. This week can show which jobs that affects and by how much.

### What to do

1. **Find the dates from host names.** Run `moves`. A week when many jobs change site together, and then return, is a flip. Look for smaller moves too: every job that ever changed site is a further test.
2. **Measure three periods.** Compare the eight weeks before, the week away and the eight weeks after, for each job. Use jobs that did not move as the control. `flip_effect` does this.
3. **Rank by minutes added, not percentage.** That gives the list of jobs that depend on location.
4. **Look for leftovers.** If a job came home but stayed slower, suspect a folder path, connection setting or server name that still points to New Jersey.
5. **Exclude the flip week from every other baseline.** Otherwise it will appear as an unexplained slowdown.

### Why the folder location matters

Where the job runs matters less than how far it is from the files and database it uses. For each job, record three places: the relay it runs on, the NAS folders it reads and writes, and the database it queries.

Both sites are live, so a job moved to New Jersey may have used the New Jersey database rather than reaching back to Toronto. If so, the NAS drive becomes a stronger suspect than the database. The connection settings in the exported configuration should show which one each job used.

Each small read or write waits for a round trip across the network. If a round trip between the sites takes 10 milliseconds, 100,000 of them take about 17 minutes. The real figure may differ, so ask the team if anyone knows it. Microsoft describes the same effect for [Windows shared drives over long distances](https://learn.microsoft.com/en-us/archive/blogs/neilcar/smbcifs-performance-over-wan-links) and for [many small reads and writes](https://learn.microsoft.com/en-gb/azure/architecture/antipatterns/chatty-io).

The size of the slowdown shows the reason:

| Extra time in New Jersey | Likely reason | Likely fix |
| --- | --- | --- |
| Same few seconds on every run | Connecting or logging in across sites | Point to the local server, or keep the connection open |
| Grows with number of rows | One database call per row | Fetch or write rows in batches |
| Grows with number of files | Opening, listing or checking files one at a time | Copy the folder locally first, or bundle the files |
| Grows with file size | Slow drive or limited bandwidth | Move the file once, compressed, then work locally |
| Same percentage on every job | Slower or smaller servers | Compare server size and settings |
| Slow at first, then normal | Cold caches after the move | None needed. Allow for it in the recovery plan. |

If the NAS drive is the cause, jobs that only query the database should barely change. Split jobs into “reads or writes the NAS drive” and “does not”, and compare the two groups. Also check which relay and which NAS drive each job used that week, since a job may have run in New Jersey while still using Toronto files.

### Cautions

- One week gives a daily job only five weekday runs. In the made-up test, unaffected jobs read as much as 14% slower by chance. Trust large effects, and those seen in jobs that run many times a day.
- During the flip, all the moved jobs shared fewer or different servers. Check the neighbour count before blaming distance.
- Distribution traffic may have changed direction that week. That detail is gone, but odd and even SIDs may still show it.
- If another exercise is planned, set it up as a test: save Distribution summaries, and note the relay, NAS folders and database each job used.

## Production issues you may not have considered

Most of these leave a trace in start times, end times and host names, so you can check them without new access. None has been confirmed on this system. Start with these six, because they fit what is already known and are easy to miss:

1. **Runs that are too fast.** A job that finishes in a third of its normal time may have read data that had not arrived from the other site.
2. **Run times that jump by exactly 30, 60 or 300 seconds.** That is usually a timeout and a retry, not slow work.
3. **Inbound folders that are never cleaned out.** Listing a folder with a million old files is slow even when only ten are new.
4. **Year-to-date and month-to-date loads.** They grow, then reset on the 1st, which can look like a season. 1 January is the next test.
5. **Settings left over from the site flip.** A job can run in Toronto again but still read a New Jersey folder.
6. **A few seconds added to everything.** Slow logins or name lookups barely show in a long job but can double a short one.

### Between servers and sites

| Issue | Why it is easy to miss | How to see it in your data |
| --- | --- | --- |
| Reading before the other site has caught up | The job succeeds, and looks fast | Unusually short runs, followed by a rerun or a correction later that day |
| One huge update blocks the sync queue | The job that caused it finishes normally. The jobs behind it suffer. | In Distribution, one process with a very large burst, then slow jobs at the other site |
| Both sites update the same records | Each side looks normal alone | In Distribution, the same SID updated from both sites within minutes |
| Server clocks disagree | Every duration looks correct | A child job that seems to start before its parent ended, always on the same host pair |
| A job runs on both sites at once after a flip | Both copies succeed | Same job, overlapping times, two hosts |
| Sites patched or sized differently | It shows only when jobs move | Same job, same volume, different host, different speed |
| The slow server sets the pace | Averages hide it | When work is split across servers, the total follows the slowest one |

### Scheduling

| Issue | Why it is easy to miss | How to see it in your data |
| --- | --- | --- |
| Everything starts on the hour | Each job is reasonable alone | Run time by minute of start: compare :00 with :07 |
| Schedules that drift into step | Clashes look random | A 7-minute job and a 15-minute job start together every 105 minutes. Look for slowdowns at a fixed interval. |
| A long run pushes back the next one | Nothing is recorded as slow | Fewer runs that day, or longer gaps between starts |
| A limit on how many jobs run at once | Run times stay normal | Start delays appear only when a certain number of jobs are active |
| Retries pile onto a struggling system | The retry looks like new demand | More runs than scheduled, clustered after a failure |
| Manual holds and reruns | They are not in the schedule | Starts at odd minutes, often in one region’s office hours |

### Data shape

| Issue | Why it is easy to miss | How to see it in your data |
| --- | --- | --- |
| Reference data grew, not trades | Trade counts are flat | Slow climb that trade volume does not explain. Check accounts, securities and prices. |
| One backdated correction | One trade among thousands | Slow days match the oldest trade date touched, not the count |
| One very large fund or client | The total is unchanged | Run time follows the biggest fund’s share |
| Data no longer fits in memory | Nothing changed that day | Run time is smooth up to a certain volume, then jumps every time volume passes it |
| Folder, log or temporary file build-up | It is outside the database | Slow climb that drops suddenly after a clean-up |
| The database chose a different way to run the same query | No release, no volume change | A step on one job only, on a normal day, that sometimes reverses by itself |

### Servers and background work

| Issue | Why it is easy to miss | How to see it in your data |
| --- | --- | --- |
| Backups, virus scans, snapshots | They are not in the job scheduler | Slowness belongs to a clock time, not a job. Whatever runs at 02:00 is slow. |
| Debug logging left on after an incident | It is a setting, not a release | A small step across one application, starting the day of an incident |
| Connections or files never released | It resets every Saturday | Climbs through the week, worst on Friday |
| Work outside Control-M loads the server | It never appears in the job history | All jobs on one host slow for hours or days, then recover |
| Failing disk or nearly full storage | It still works | One host gets steadily less consistent before it gets slower |
| Restarted servers are cold | It is expected, so it is ignored | The first runs after a restart. Watch jobs that start soon after. |

### People and outside systems

| Issue | Why it is easy to miss | How to see it in your data |
| --- | --- | --- |
| Staff running reports or exports | It is not a job | Slower in one region’s office hours, worst at month-end |
| An outside settlement system responds slowly | The delay is not yours | Only trades bound for one settlement system ID are slow |
| Audit extracts and security scans | They come quarterly or yearly | Spikes at the same time each quarter that match no release |
| Monitoring and this investigation | Nobody suspects the observer | Slowness that began when new queries or dashboards did |

### What published sources add

- Google describes job schedules that line up only now and then and overload a shared resource. It is hard to spot because [each job looks fine alone](https://sre.google/sre-book/data-processing-pipelines/). Plot the combined load instead.
- Retries at several layers multiply. Google’s example turns [four attempts at three layers into 64](https://sre.google/sre-book/addressing-cascading-failures/) on the database.
- Google Cloud lists [large transactions, tables without primary keys, long queries and schema changes](https://docs.cloud.google.com/sql/docs/mysql/replication/replication-lag) as causes of slow database copying. That page covers MySQL, so treat it as a checklist for Distribution, not proof.
- AWS rates [differences between main and recovery sites](https://docs.aws.amazon.com/wellarchitected/latest/framework/rel_planning_for_recovery_config_drift.html) as high risk, especially when they are kept in step by hand.

## Distribution: capture small windows before they expire

Pull only the minutes around a slow run, plus one normal run of the same job from the same week. Save counts, not raw rows. Those counts then become a permanent history.

### Limits on every query

- Always filter by time window first, and confirm the time column is indexed before the first run.
- Keep each window to 60 minutes or less. Split longer jobs into several windows.
- Always aggregate. Return raw rows only for one process, one update type and at most 1,000 rows.
- Do not query it yourself during the trading day. Prepare the list of windows, and let the team run their query or approve how it is run, outside trading hours.
- Agree these numbers with whoever owns Distribution. They are cautious starting points, not known limits.

### After-hours routine

1. Run `capture_plan` on the local job history. Distribution keeps about a week, so two pulls a week outside trading hours should cover every day. The plan lists slow runs, a matched normal run for each, and a date to pull them by.
2. For each window, get update counts by process, update type and site, using the team’s existing Distribution query. Save the result locally.
3. Compare slow with normal, by process and update type. Rank by the difference in updates per minute, not the total.
4. For the top one or two processes only, look at which tables and SIDs were touched.
5. Separately, save one fixed summary for the same few 15-minute windows every day. This gives you a normal baseline that does not depend on something having gone wrong.

### Questions worth testing

- **Cause or effect:** Did the update burst start before the job slowed, or after? Only a burst that starts first can be a cause.
- **Direction:** Is the burst from New Jersey, Toronto or both? A one-sided burst points to one site’s batch work.
- **Repeated updates:** Divide updates by distinct SIDs. A high ratio means the same records are rewritten many times, which could be avoidable work.
- **Updates per trade:** If this ratio rises over the weeks while trades stay flat, an application has become noisier.
- **Delay between sites:** If both the original and applied times are stored, measure the gap. It shows a backlog directly.

### The odd and even SIDs may show past site activity

Both sites are live, and odd and even counters stop them creating the same SID. Odd or even should therefore show which site created each trade. That gives you the New Jersey and Toronto split for every day in your trade history, with no Distribution data at all.

Toronto uses even numbers and New Jersey uses odd. Check a few known trades first, then test three things:

- Do slow days line up with an unusual split between the sites?
- Does the split move during the site flip? It should, if trade creation moved too.
- Do jobs slow more when the other site is busy? That would point to synchronization, not local load.

## Grafana: check for access, then ask for what is missing

Grafana covers New Jersey and Toronto, but nobody has set up or tested API access yet. It should be possible in principle, because [every Grafana instance has an HTTP API](https://grafana.com/docs/grafana/v12.4/developer-resources/api-reference/http-api.md). Whether this one can be reached depends on the network and on permissions.

This could fill a real gap. Grafana may hold server, NAS drive and process measurements that job times cannot show.

### Ask the team for these

Ask for all of them in one message, before trying to connect:

1. **The address of each Grafana.** Is there one for New Jersey and one for Toronto, or one for both?
2. **How to reach it** from where you run: VPN, proxy, and the company certificate if needed.
3. **A service account token for each one**, with the Viewer role. A Grafana administrator creates it under [Administration, Users and access, Service accounts](https://grafana.com/docs/grafana/v13.4/developer-resources/api-reference/http-api/authentication.md).
4. **Approval from whoever owns Grafana** to query it from a script, and any limits they want.
5. **The dashboards that matter** for the hubs, relays, NAS drives, calculation manager and message server.
6. **The data sources behind them**, with their type and ID, and how long each keeps its data.

The token must be set as an environment variable by a person. Never ask for it in a prompt, and never write it to a file, log or report.

### What to expect

- The [Viewer role](https://grafana.com/docs/grafana/next/administration/roles-and-permissions.md) can view dashboards and query data sources. That should be enough.
- [Listing data sources](https://grafana.com/docs/grafana/latest/developer-resources/api-reference/http-api/api-legacy/data_source/) needs an extra permission, `datasources:read`. If that is refused, ask for the IDs instead.
- From version 13, the older `/api` addresses are [being replaced by `/apis`, but still work](https://grafana.com/docs/grafana/v13.3/developer-resources/api-reference/http-api/api-legacy.md). Check the version first.
- Grafana mostly displays data held elsewhere, so history depends on the source. If that is Prometheus, the [default is only 15 days](https://prometheus.io/docs/operating/storage).

### Test the connection

This script only reads. It reports the version, whether the token works, and which dashboards and data sources are visible. It was tested against a stand-in server, not a real Grafana.

```python
"""grafana_check: read-only test of whether a Grafana API can be reached, and what it holds.
Set these in the shell first. Never paste the token into a prompt, a file or a ticket.
  GRAFANA_URL    https://...   (repeat the run for each site)
  GRAFANA_TOKEN  service account token
  GRAFANA_CA     optional path to the company certificate file"""
import json, os, ssl, urllib.error, urllib.parse, urllib.request

URL = os.environ["GRAFANA_URL"].rstrip("/")
TOKEN = os.environ.get("GRAFANA_TOKEN", "")
CTX = ssl.create_default_context(cafile=os.environ.get("GRAFANA_CA") or None)
HINT = {401: "token missing, wrong or expired", 403: "token works but its role is not allowed to do this",
        404: "path not found: check for a sub-path such as /grafana in the URL"}

def call(path, body=None, auth=True):
    head = {"Accept": "application/json", "Content-Type": "application/json"}
    if auth and TOKEN: head["Authorization"] = "Bearer " + TOKEN
    req = urllib.request.Request(URL + path, headers=head, data=json.dumps(body).encode() if body else None)
    try:
        with urllib.request.urlopen(req, timeout=15, context=CTX) as r:
            return json.loads(r.read()), None
    except urllib.error.HTTPError as e:
        return None, f"{e.code} {HINT.get(e.code, e.reason)}"
    except json.JSONDecodeError:
        return None, "reply was not JSON: probably a login page in front of Grafana"
    except (urllib.error.URLError, TimeoutError, OSError) as e:
        return None, f"cannot connect: {getattr(e, 'reason', e)} (VPN, firewall, proxy or certificate)"

def check():
    health, err = call("/api/health", auth=False)
    print("1. reachable:   ", err or f"yes, version {health.get('version', 'hidden')}, database {health.get('database')}")
    if err: return
    org, err = call("/api/org")
    print("2. token:       ", err or f"accepted, organization {org.get('name')}")
    if err: return
    dash, err = call("/api/search?type=dash-db&limit=1000")
    print("3. dashboards:  ", err or len(dash))
    for d in (dash or [])[:40]: print("     ", d.get("folderTitle", "General"), "/", d["title"])
    src, err = call("/api/datasources")
    print("4. data sources:", err or "")
    for s in src or []: print("     ", s["type"], "|", s["name"], "|", s["uid"])

def query(uid, start_ms, end_ms, **spec):
    """One small query. spec depends on the source, e.g. expr="up" for Prometheus."""
    q = dict(refId="A", datasource={"uid": uid}, intervalMs=60000, maxDataPoints=500, **spec)
    return call("/api/ds/query", {"from": str(start_ms), "to": str(end_ms), "queries": [q]})

if __name__ == "__main__":
    check()
```

### Once connected

- Pull small windows around known slow runs, with a normal run beside each. Do not download whole dashboards.
- Start with processor, memory and disk wait on both relays, NAS drive response time at each site, and calculation manager memory across the week.
- Match host names in Grafana with those in the job data before comparing.
- Save a small daily summary from the first day, since older detail may be deleted.
- If the numbers sit in a database you can already query, use that directly.

If access is refused or slow to arrive, ask for a CSV export of one or two panels for a slow day and a normal day. Nothing else in this brief depends on Grafana.

## Calendar

Each year has only four clock states, and every change between them moves exactly one region. That makes them a better variable than month or season. The dates below come from the standard time zone database for 2016 to 2027.

| State | On summer time | When | Days a year | New York to London | London to Sydney | New York to Sydney |
| --- | --- | --- | --- | --- | --- | --- |
| A | Sydney only | Early November to mid-March | 127–128 | 5 h | 11 h | 16 h |
| B | North America, Sydney | 2–3 weeks in March, 1 week from late October | 21–28 | 4 h | 11 h | 15 h |
| C | All three | 1 week from late March, 3–4 weeks in October | 28–35 | 5 h | 10 h | 15 h |
| D | North America, Europe | Early April to early October | 182–189 | 5 h | 9 h | 14 h |

Singapore never changes its clocks. New Jersey and Toronto changed together throughout the period. The table assumes Sydney or Melbourne time, because Queensland does not use summer time.

**How to use the states**

- A shift between A and B points to North America. Between B and C it points to Europe. Between C and D it points to Australia.
- A true clock effect returns whenever the same state returns, in spring and in autumn. One that appears only in spring is more likely quarter-end or Easter.
- All six changes fall on a Sunday, the day after a possible release. Check the release list before crediting the clock.
- The next changes are 14 March, 28 March and 4 April 2027.

### A useful test on Monday 28 December

Toronto, London and Sydney markets are closed that day while New York is open. It is a rare weekday with little activity from three regions, and it follows a Saturday restart.

| Market | Thu 24 Dec | Fri 25 Dec | Mon 28 Dec |
| --- | --- | --- | --- |
| [Toronto](https://www.tsx.com/en/trading/calendars-and-trading-hours/calendar) | Closes 1:00 pm | Closed | Closed |
| New York | [Closes early](https://www.newsquawk.com/headlines/newsquawkmarket-holiday-calendar-december-2026---january-2027) | Closed | [Open](https://www.financecalendar.com/?p=2622) |
| [London](https://www.londonstockexchange.com/en/resources/markets-products/business-days?language=en) | Closes 12:30 pm | Closed | Closed |
| [Sydney](https://www.asx.com.au/markets/market-resources/trading-hours-calendar/cash-market-trading-hours/trading-calendar) | Closes early, 2:10 pm | Closed | Closed |
| [Singapore](https://www.tradinghours.com/exchanges/sgx/market-holidays/2018) | Half day | Closed | No closure listed |

Save Distribution summaries for 28 December and for a normal Monday such as 11 January. The 28 December data will expire around 4 January. A job that stays slow on the 28th is probably not slowed by Canadian, UK or Australian load.

### Market changes to mark on the timeline

| Date | Change |
| --- | --- |
| 27 and 28 May 2024 | Canada, then the US, move from settling two days after trade to one ([SIFMA](https://www.sifma.org/issues/financial-risk-management/shortening-settlement-cycle)) |
| 11 October 2027 | UK and EU planned move to one day ([DTCC](https://www.dtcc.com/Initiatives/accelerated-settlement)) |

A shorter settlement cycle leaves less time for the same work, so more jobs run close together. Check whether neighbour counts rose after May 2024. If they did for North American jobs, October 2027 is likely to do the same for European ones, and you can plan for it.

Also mark month-end, quarter-end, index rebalances and option expiries.

## Code

Two Python modules do the work, using only pandas and numpy. The first covers connections 1, 2 and 6, the release test and the Distribution capture list.

It was tested on five years of made-up job runs, about 37,000 of them, with known causes planted. It found the planted release step, unbounded load, clock effect and noisy neighbour, and flagged none of 16 unaffected jobs in the release test. It has not been run on real data, so check the first results by hand.

Both modules keep only the last five years of runs. Pass the full trade count history, though: jobs that load old trades follow the true running total.

```python
"""jobperf: tests for WHY a job slowed. Needs pandas + numpy only.
runs:   job, host, start, end   (start/end = tz-aware UTC timestamps, one row per execution)
volume: Series, index = business date, value = trades that day. Pass its FULL history, not only the last 5 years:
        growth_scan needs the true running total, because old trades still get loaded.
"""
import numpy as np, pandas as pd
from zoneinfo import ZoneInfo

OPS_TZ = "America/New_York"          # run times are stored in Eastern time
RESTART_HOUR = 6                     # CONFIRM: local hour of the Saturday restart
KEEP_YEARS = 5                       # older runs tend to skew results

def regime(day):
    """A/B/C/D = which of US, Europe, Sydney are on summer time that day."""
    noon = pd.Timestamp(day).replace(hour=12)
    on = lambda z: bool(noon.tz_localize(ZoneInfo(z)).dst())
    us, eu, au = on("America/New_York"), on("Europe/London"), on("Australia/Sydney")
    return {(0,0,1): "A", (1,0,1): "B", (1,1,1): "C", (1,1,0): "D"}.get((us, eu, au), "?")

def add_clock(runs):
    r = runs[runs.start >= runs.start.max() - pd.DateOffset(years=KEEP_YEARS)].copy()
    loc = r.start.dt.tz_convert(OPS_TZ)
    r["secs"] = (r.end - r.start).dt.total_seconds().clip(lower=1)
    r["day"] = loc.dt.tz_localize(None).dt.normalize()
    shifted = loc.dt.tz_localize(None) - pd.Timedelta(hours=RESTART_HOUR)
    since_sat = (shifted.dt.dayofweek - 5) % 7
    r["cycle"] = shifted.dt.normalize() - pd.to_timedelta(since_sat, unit="D")  # Saturday date
    near = loc.dt.tz_localize(None).dt.round("h")            # 02:58 and 03:01 share a slot
    r["slot"] = near.dt.dayofweek.astype(str) + "-" + near.dt.hour.astype(str)  # like with like
    days = pd.Series(r.day.unique())
    r["regime"] = r.day.map(dict(zip(days, days.map(regime))))
    return r

def add_residual(r, volume):
    """y = log runtime after removing the job's normal level for that slot and its volume effect."""
    r = r.copy()
    r["vol"] = r.day.map(volume).astype(float)
    r["ly"], r["lv"] = np.log(r.secs), np.log(r.vol.clip(lower=1))
    g = r.groupby(["job", "slot"])
    yd, vd = r.ly - g.ly.transform("median"), r.lv - g.lv.transform("median")
    q = r.groupby(["job", "slot", r.day.dt.to_period("Q")])  # within-quarter, so drift can't leak in
    yq, vq = r.ly - q.ly.transform("mean"), r.lv - q.lv.transform("mean")
    beta = (yq * vq).groupby(r.job).sum() / (vq ** 2).groupby(r.job).sum().replace(0, np.nan)
    r["y"] = yd - r.job.map(beta).fillna(0) * vd.fillna(0)
    return r

def add_neighbours(r, by="host", col="crowd"):
    """Mean number of OTHER jobs on the same host during the job's EXPECTED window.
    Use by="process" for reports that share one process, such as the calculation manager.
    The actual window would be circular: a slow run overlaps more jobs because it is slow."""
    r = r.copy()
    r[col] = 0.0
    epoch = pd.Timestamp("2000-01-01", tz="UTC")
    want = r.groupby(["job", "slot"]).secs.transform("median")
    for _, h in r.groupby(by):
        s = (h.start - epoch).dt.total_seconds().to_numpy()
        e = s + h.secs.to_numpy()
        ss, es = np.sort(s), np.sort(e)
        cs, ce = np.r_[0, ss.cumsum()], np.r_[0, es.cumsum()]
        def busy(t):                  # job-seconds consumed on this host up to time t
            i, j = np.searchsorted(ss, t, "right"), np.searchsorted(es, t, "right")
            return (i * t - cs[i]) - (j * t - ce[j])
        w = want.loc[h.index].to_numpy()
        r.loc[h.index, col] = (busy(s + w) - busy(s) - np.minimum(h.secs, w)) / w
    return r

def step_at(jobs, job, sat, weeks=4):
    """Change in y across one Saturday, same slots, whole weeks each side.
    jobs = dict(tuple(r.groupby("job")))"""
    sat, k = pd.Timestamp(sat), pd.Timedelta(weeks=weeks)
    j = jobs[job]; j = j[(j.cycle >= sat - k) & (j.cycle < sat + k)]
    m = j.assign(post=j.cycle >= sat).groupby(["slot", "post"]).y.median().unstack()
    return np.nan if m.shape[1] < 2 else float((m[True] - m[False]).mean())

def release_effect(jobs, job, sat, controls, placebo_sats, weeks=4):
    """Step at the release, minus the same step in untouched jobs, ranked against quiet Saturdays."""
    def net(s):
        return step_at(jobs, job, s, weeks) - pd.Series([step_at(jobs, c, s, weeks) for c in controls]).median()
    eff, null = net(sat), np.array([net(s) for s in placebo_sats])
    null = null[~np.isnan(null)]
    p = (1 + (np.abs(null) >= abs(eff)).sum()) / (1 + len(null))
    return dict(job=job, sat=str(sat)[:10], pct=100 * (np.exp(eff) - 1), p=p, placebos=len(null))

def growth_scan(r, volume):
    """Unbounded-scan suspects: runtime follows the all-time total, not the day's trades."""
    total, out = volume.cumsum(), []
    for job, j in r.groupby("job"):
        d = j.groupby("day").secs.median()
        X = np.c_[np.ones(len(d)), volume.reindex(d.index), total.reindex(d.index)].astype(float)
        ok = ~np.isnan(X).any(1); X, v = X[ok], d.to_numpy()[ok]
        sse = lambda cols: ((v - X[:, cols] @ np.linalg.lstsq(X[:, cols], v, rcond=None)[0]) ** 2).sum()
        full = np.linalg.lstsq(X, v, rcond=None)[0]
        out.append(dict(job=job, from_total=1 - sse([0,1,2]) / sse([0,1]),
                        from_day=1 - sse([0,1,2]) / sse([0,2]), sec_per_m_rows=full[2] * 1e6))
    return pd.DataFrame(out).sort_values("from_total", ascending=False)

def regime_check(r, job, weeks=3):
    """Shift during each B window against the weeks either side. DST needs the SAME sign spring and autumn."""
    j, k = r[r.job == job], pd.Timedelta(weeks=weeks)
    days = j[j.regime == "B"].day.drop_duplicates().sort_values()
    out = []
    for _, w in days.groupby((days.diff() > pd.Timedelta(days=5)).cumsum()):
        near = j[(j.day >= w.min() - k) & (j.day <= w.max() + k) & (j.regime != "B")]
        out.append(dict(season="spring" if w.min().month < 7 else "autumn",
                        shift=j[j.day.isin(w)].y.median() - near.y.median()))
    return pd.DataFrame(out).groupby("season")["shift"].agg(["median", "count", lambda s: (s > 0).mean()])

def crowd_effect(r, job, col="crowd"):
    """% slowdown per extra neighbour, comparing runs in the same slot and the same month."""
    j = r[r.job == job]
    key = [j.slot, j.day.dt.to_period("M")]
    c, y = j[col] - j[col].groupby(key).transform("mean"), j.y - j.y.groupby(key).transform("mean")
    if c.std() < 0.05: return dict(job=job, pct_per_neighbour=None, t=None)   # never crowded: no test
    b = (c * y).sum() / (c ** 2).sum()
    se = np.sqrt(((y - b * c) ** 2).sum() / max(len(j) - 2, 1) / (c ** 2).sum())
    return dict(job=job, pct_per_neighbour=100 * (np.exp(b) - 1), t=b / se)

def capture_plan(r, now, keep_days=7, slow=0.25, pad_min=10, limit=20):
    """Distribution windows to pull before they expire: each slow run plus a normal run of the same job."""
    r = r[r.start >= now - pd.Timedelta(weeks=8)]
    r = r.assign(rel=r.y - r.groupby("job").y.transform("median"))    # slow against the last 8 weeks
    recent = r[r.start >= now - pd.Timedelta(days=keep_days)]
    pad, out = pd.Timedelta(minutes=pad_min), []
    for i, a in recent[recent.rel > np.log1p(slow)].nlargest(limit, "rel").iterrows():
        ok = recent[(recent.job == a.job) & (recent.rel.abs() < 0.10)]
        ok = ok.assign(gap=(ok.start.dt.hour - a.start.hour).abs()).sort_values("gap")
        for kind, x in [("slow", a)] + [("control", c) for _, c in ok.head(1).iterrows()]:
            out.append(dict(case=i, kind=kind, job=x.job, host=x.host, t0=x.start - pad, t1=x.end + pad,
                            pct_slow=round(100 * (np.exp(x.rel) - 1)),
                            pull_by=x.start + pd.Timedelta(days=keep_days - 1)))
    return pd.DataFrame(out)
```

### How to run it

```python
from jobperf import *

def eastern(s):
    """Database times are Eastern with no zone. The repeated hour in November is ambiguous, so it becomes blank."""
    return pd.to_datetime(s).dt.tz_localize("America/New_York", ambiguous="NaT", nonexistent="shift_forward").dt.tz_convert("UTC")

runs["start"], runs["end"] = eastern(runs["start"]), eastern(runs["end"])
runs = runs.dropna(subset=["start", "end"])

r = add_neighbours(add_residual(add_clock(runs), volume))
jobs = dict(tuple(r.groupby("job")))

suspects = growth_scan(r, volume).head(20)                       # connection 2
crowded = pd.DataFrame([crowd_effect(r, j) for j in jobs])       # connection 1
regime_check(r, "JOB_NAME")                                      # connection 6

# Second check on one release. controls = jobs whose files the release did not touch.
# restart_only = Saturdays with a restart and no release, not within weeks of the release tested.
release_effect(jobs, "JOB_NAME", "2024-06-01", controls, restart_only)

capture_plan(r, now=pd.Timestamp.now(tz="UTC"))                  # Distribution windows, daily
```

**Known weak points**

- The smallest possible p-value is 1 divided by the number of quiet Saturdays plus one. With 29 of them it is about 0.03, so testing many jobs will still produce false hits.
- Other releases can fall inside the four weeks on each side. Shorten the window when releases are frequent.
- `growth_scan` also ranks jobs with one large permanent step. Look at the chart before opening the code.
- Slots use Eastern time. A job that follows London or Sydney hours will seem to move by an hour when clocks change.
- `crowd_effect` shows that crowding and slowness go together. It does not name the neighbour responsible.
- The code needs Python 3.9 or later. RHEL 7 comes with an older version, so run it only on the analysis machine.

### Second module: links, weekly view, short jobs, job changes and the site flip

This builds on `jobperf`. On made-up data it found the planted links, the flip week, a leftover setting, a short job that had slowed, planted timeouts, missing days and too-fast runs. It also found a new job that took over work, a moved start time and a long-running process that slowed through the week.

```python
"""joblinks: which job delays which, week by week, and what a site flip changed.
Input r = output of add_residual(add_clock(runs), volume) from jobperf (columns job, host, start, end, day, cycle, y)."""
import numpy as np, pandas as pd
from jobperf import OPS_TZ, regime

def daily(r, span=41, frequent=12):
    """One row per job run-of-day. Minutes late are against that run's own recent normal, so schedule moves are absorbed.
    Jobs with more than `frequent` runs a day become one row per hour, where "late" = extra minutes of work that hour."""
    r = r.sort_values("start").copy()
    many = r.groupby(["job", "day"]).size().groupby("job").median()
    often = r.job.isin(many[many > frequent].index)
    f, r = r[often], r[~often].copy()
    r["node"] = r.job + "#" + (r.groupby(["job", "day"]).cumcount() + 1).astype(str)   # 2nd run of the day = #2
    mins = lambda t: (t.dt.tz_convert(OPS_TZ).dt.tz_localize(None) - r.day).dt.total_seconds() / 60
    r["s"], r["e"] = mins(r.start), mins(r.end)
    if len(f):
        hr = f.start.dt.tz_convert(OPS_TZ).dt.hour
        h = f.groupby(["job", "day", hr.rename("hr")]).agg(host=("host", "first"), cycle=("cycle", "first"),
                                                           secs=("secs", "sum")).reset_index()
        h["node"] = h.job + "@" + h.hr.astype(str).str.zfill(2) + "h"
        h["s"], h["y"] = h.hr * 60.0, np.log(h.secs)
        h["e"] = h.s + h.secs / 60
        r = pd.concat([r, h], ignore_index=True).sort_values("day")
    base = lambda c: r.groupby("node")[c].transform(lambda v: v.rolling(span, center=True, min_periods=5).median())
    r["late_start"], r["late_end"], r["slow"] = r.s - base("s"), r.e - base("e"), r.y - base("y")
    return r

def find_links(d, lag_hours=12, shifts=range(3, 23), max_parents=3, margin=1.5):
    """Suspected parent -> child pairs. The threshold comes from the data: pairs are re-scored with the parent's
    day shifted by 3 to 22 days, where no real same-day link can exist, and a link must beat that."""
    wide = lambda c: d.pivot_table(index="day", columns="node", values=c, aggfunc="first")
    def prep(M):                                   # drop whole-day shocks, then rank so single spikes don't rule
        M = M.sub(M.median(axis=1), axis=0).rank()
        return ((M - M.mean()) / M.std()).fillna(0)
    E, S, Y = prep(wide("late_end")), prep(wide("late_start")), prep(wide("slow"))
    s, e, n = d.groupby("node").s.median(), d.groupby("node").e.median(), len(E)
    s, e = s.reindex(E.columns).to_numpy(), e.reindex(E.columns).to_numpy()
    before = (s[:, None] < s[None, :]) & (s[None, :] - e[:, None] < lag_hours * 60)     # parent starts first
    out = []
    for kind, T in [("delays start", S), ("slows run", Y)]:
        P, C = E.to_numpy(), T.to_numpy().copy()
        null = np.concatenate([np.abs(P[:-k].T @ C[k:] / (n - k))[before] for k in shifts])
        cut = margin * np.quantile(null, 0.9999)
        for step in range(max_parents):            # strongest parent first, remove its effect, look again
            R = np.where(before, P.T @ C / n, 0)
            best = R.argmax(axis=0)
            for c in np.flatnonzero(R.max(axis=0) > cut):
                p = best[c]
                out.append(dict(parent=E.columns[p], child=E.columns[c], kind=kind, strength=R[p, c],
                                cut=cut, gap_min=s[c] - e[p]))
                C[:, c] -= R[p, c] * P[:, p]
    return pd.DataFrame(out).sort_values("strength", ascending=False, ignore_index=True)

def knock_on(d, parent, child):
    """Dose test for one pair: does the child suffer more the later the parent finishes?"""
    p, c = (d[d.node == x].set_index("day") for x in (parent, child))
    j = p[["e", "late_end"]].join(c[["s", "late_start", "slow"]], how="inner")
    spare = (j.s - j.e).rename("parent finished")
    band = pd.cut(spare, [-np.inf, 0, 30, 60, 120, np.inf],
                  labels=["after child started", "0-30 min before", "30-60", "60-120", "over 2 h before"])
    t = j.groupby(band, observed=True).agg(days=("slow", "size"), child_late_start=("late_start", "median"),
                                           child_slow_pct=("slow", lambda v: 100 * (np.exp(v.median()) - 1)))
    return t.round(1)

def weekly_view(d, links, cycle, late=10):
    """One Saturday-to-Friday cycle: every late finish, and the job where that delay began."""
    w = d[(d.cycle == pd.Timestamp(cycle)) & (d.late_end >= late)]
    lateness = w.set_index(["day", "node"]).late_end
    parents = links.groupby("child").parent.apply(list).to_dict() if len(links) else {}
    def root(day, node, seen=()):
        up = [p for p in parents.get(node, []) if (day, p) in lateness.index and p not in seen]
        return root(day, max(up, key=lambda p: lateness[day, p]), seen + (node,)) if up else node
    w = w.assign(began_at=[root(a, b) for a, b in zip(w.day, w.node)],
                 weekday=w.day.dt.strftime("%a %d"))
    grid = w.pivot_table(index="node", columns="day", values="late_end").round(0)
    order = d.groupby("node").s.median()
    grid = grid.loc[order.reindex(grid.index).sort_values().index]
    grid.columns = [c.strftime("%a %d") for c in grid.columns]
    blame = w.groupby("began_at").agg(late_finishes=("node", "size"), minutes=("late_end", "sum"),
                                      jobs_hit=("node", "nunique")).sort_values("minutes", ascending=False)
    return grid, blame.round(0)

def moves(r, site_of):
    """Every change of site, by job and week. Many jobs moving together and back = a planned flip."""
    w = (r.assign(site=r.host.map(site_of)).groupby(["job", "cycle"]).site
          .agg(lambda v: v.mode().iat[0]).rename("site").reset_index().sort_values(["job", "cycle"]))
    w["was"] = w.groupby("job").site.shift()
    m = w[w.was.notna() & (w.site != w.was)]
    return m.groupby(["cycle", "was", "site"]).job.agg(["size", list]).rename(columns={"size": "jobs"}).reset_index()

def flip_effect(r, start, end, site_of, away="NJ", weeks=8):
    """Per job: % change while away, and % left over after coming home, net of jobs that did not move."""
    start, end, k = pd.Timestamp(start), pd.Timestamp(end), pd.Timedelta(weeks=weeks)
    x = r[(r.cycle >= start - k) & (r.cycle < end + k)].copy()
    x["when"] = np.select([x.cycle < start, x.cycle < end], ["before", "away"], "after")
    x["site"] = x.host.map(site_of)
    m = x.groupby(["job", "slot", "when"]).y.median().unstack().dropna()
    t = pd.DataFrame({"away": m["away"] - m["before"], "left_over": m["after"] - m["before"]}).groupby("job").mean()
    main = lambda w: x[x.when == w].groupby("job").site.agg(lambda v: v.mode().iat[0])
    t["moved"] = (main("away") == away) & (main("before") != away)
    t[["away", "left_over"]] -= t.loc[~t.moved, ["away", "left_over"]].median()
    mins = x[x.when == "before"].groupby("job").secs.median() / 60
    t["extra_min"] = mins * (np.exp(t.away) - 1)
    t[["away", "left_over"]] = 100 * (np.exp(t[["away", "left_over"]]) - 1)
    t = t.rename(columns={"away": "away_pct", "left_over": "left_over_pct"})
    return t.round(1).sort_values("extra_min", ascending=False)

def short_jobs(r, recent=8, prior=52, max_secs=120, min_runs=50):
    """Short jobs that run often: weekly total, how full their schedule is, and WHY the total moved.
    Compares the last `recent` cycles with the `prior` cycles before them."""
    r = r.sort_values(["job", "start"]).copy()
    prev = r.groupby("job")
    r["every"] = prev.start.diff().dt.total_seconds()
    r["overlap"] = prev.end.shift() > r.start                 # started before its own last run ended
    w = r.groupby(["job", "cycle"]).agg(runs=("secs", "size"), avg_s=("secs", "mean"), total=("secs", "sum"),
                                        every_s=("every", "median"), overlaps=("overlap", "sum")).reset_index()
    cyc = np.sort(w.cycle.unique())[1:-1]                     # drop part weeks at each end
    now, old = cyc[-recent:], cyc[-recent - prior:-recent]
    med = lambda c: w[w.cycle.isin(c)].groupby("job").median(numeric_only=True)
    a, b = med(old), med(now)
    t = pd.DataFrame(dict(runs=b.runs, avg_s=b.avg_s, hours_week=b.total / 3600, full_pct=100 * b.avg_s / b.every_s,
                          overlaps=b.overlaps, extra_min_slower=(b.avg_s - a.avg_s) * (a.runs + b.runs) / 120,
                          extra_min_more_runs=(b.runs - a.runs) * (a.avg_s + b.avg_s) / 120))
    t = t[(b.avg_s <= max_secs) & (b.runs >= min_runs)]
    return t.assign(extra=t.extra_min_slower + t.extra_min_more_runs).sort_values("extra", ascending=False).round(1)

def odd_runs(r, waits=(10, 30, 60, 120, 180, 300, 600)):
    """Signals that a search for slow runs never shows. One row per job, last 26 cycles."""
    r = r[r.cycle > r.cycle.max() - pd.Timedelta(weeks=26)]
    all_days, out = r.day.nunique(), []
    for job, j in r.groupby("job"):
        normal = j.secs.median()
        extra = j.secs - normal
        tol = max(1.0, 3 * extra.abs().median())              # this job's ordinary wobble
        best, hits = None, 0
        for w in (w for w in waits if w > 4 * tol):           # a bump at exactly +w seconds, empty either side
            off = (extra - w).abs()
            near, side = int((off <= tol).sum()), ((off > tol) & (off <= 3 * tol)).sum() / 2
            if near >= 5 and near > 3 * side + 3 and near > hits:
                best, hits = w, near
        per_day, two = j.groupby("day").size(), j.sort_values("start")
        both = ((two.start < two.end.shift()) & (two.host != two.host.shift())).sum()
        out.append(dict(job=job, too_fast=int((j.secs < normal / 2).sum()), days_absent=int(all_days - len(per_day)),
                        days_with_fewer_runs=int((per_day < per_day.median()).sum()), on_two_hosts=int(both),
                        timeout_secs=best, timeout_runs=hits))
    return pd.DataFrame(out).set_index("job")

def wear_effect(r, by="process"):
    """Does a long-running process slow down as it does more work between Saturday resets?
    Each job is compared with itself in the same week and with its usual pattern for that weekday and hour,
    so neither the day of the week nor a generally busy week can explain the answer."""
    r = r.sort_values("start").copy()
    r["x"] = (r.groupby([by, "cycle"]).secs.cumsum() - r.secs) / 3600      # hours of work done since the reset
    r["yy"] = r.y
    slot, week = [r[by], r.job, r.slot, r.day.dt.to_period("Q")], [r[by], r.job, r.cycle]
    for _ in range(15):
        for key in (slot, week):
            for c in ("x", "yy"): r[c] -= r[c].groupby(key).transform("mean")
    out = []
    for p, g in r.groupby(by):
        b = (g.x * g.yy).sum() / (g.x ** 2).sum()
        se = np.sqrt(((g.yy - b * g.x) ** 2).sum() / len(g) / (g.x ** 2).sum())
        out.append({by: p, "pct_per_10h_of_work": round(100 * (np.exp(10 * b) - 1), 1), "t": round(b / se, 1), "runs": len(g)})
    return pd.DataFrame(out)

def job_changes(r, group_of, min_shift=30, weeks=4):
    """New jobs, stopped jobs and moved start times, with the effect on the whole group's weekly work.
    If one job's time falls while the group's total stays flat, the work moved. It did not get faster or slower."""
    loc = r.start.dt.tz_convert(OPS_TZ).dt.tz_localize(None)
    r = r.assign(m=(loc - r.day).dt.total_seconds() / 60, group=r.job.map(group_of).fillna(r.job))
    first = r.groupby(["job", "day"]).m.min().reset_index().merge(r[["day", "cycle"]].drop_duplicates("day"))
    wk = first.groupby(["job", "cycle"]).m.median().unstack(0)
    hours = r.groupby(["group", "cycle"]).secs.sum().unstack(0).fillna(0) / 3600
    cyc, ev = list(wk.index), []
    state = {c: regime(c + pd.Timedelta(days=2)) for c in cyc}
    for job in wk:
        seen = wk[job].dropna().index
        if cyc.index(seen[0]) >= weeks: ev.append((job, seen[0], "new job", None))
        if len(cyc) - 1 - cyc.index(seen[-1]) >= weeks:
            ev.append((job, cyc[cyc.index(seen[-1]) + 1], "stopped", None))
        v, i = wk[job].dropna(), weeks
        while i <= len(v) - weeks:
            step = v.iloc[i:i + weeks].median() - v.iloc[i - weeks:i].median()
            if abs(step) >= min_shift and abs(v.iloc[i] - v.iloc[i - 1]) >= min_shift / 2:
                clock = abs(abs(step) - 60) < 10 and state[v.index[i]] != state[v.index[i - 1]]
                ev.append((job, v.index[i], "start moved" + (" (clock change?)" if clock else ""), round(step)))
                i += weeks
            else: i += 1
    rows = []
    for job, c, what, mins in ev:
        g, k = group_of.get(job, job), cyc.index(c)
        a, b = hours[g].iloc[max(k - weeks, 0):k].median(), hours[g].iloc[k:k + weeks].median()
        rows.append(dict(week=c, job=job, change=what, minutes=mins, group=g, group_hours_before=round(a, 1),
                         group_hours_after=round(b, 1)))
    return pd.DataFrame(rows).sort_values("week", ignore_index=True) if rows else pd.DataFrame()
```

To run it, using `r` from the first module:

```python
from joblinks import *

site_of = {"HOST_A": "TOR", "HOST_B": "NJ"}             # fill in every host

d = daily(r)
links = find_links(d)                                    # job names gain #1, #2 for each run of the day
knock_on(d, "JOB_8AM#1", "JOB_NOON#1")                   # test one pair
grid, blame = weekly_view(d, links, "2026-12-12")        # the Saturday that starts the week

moves(r, site_of)                                        # find the flip dates
flip_effect(r, "START_SATURDAY", "RETURN_SATURDAY", site_of)

short_jobs(r)
odd_runs(r)

group_of = {"JOB_NAME": "GROUP_NAME"}                   # from the team's notes on dependencies
job_changes(r, group_of)                                 # new, stopped and moved jobs

# Needs a "process" column naming the process each report runs in
wear_effect(r[r.process == "CALC_MANAGER"])
add_neighbours(r, by="process", col="process_crowd")
```

**Known weak points**

- Weak links near the threshold are often false. Run `knock_on` on every pair before believing it.
- Jobs that cross midnight are assigned to the day they started, so a link from one evening to the next morning is missed. Move the day boundary to test those.
- `days_absent` counts days other jobs ran and this one did not. Weekly or monthly jobs will score high for good reason.

### Data the analysis needs

Use the queries the team has already provided. This list only describes what each step needs back.

- **Job runs:** job, host, start and end for each run, plus the process for reports in the calculation manager.
- **Trade counts:** one total per business day, over the full history.
- **First and last appearance:** the earliest and latest date for each settlement system, legal entity and fund, with its trade count.
- **Distribution, for one short window:** the number of updates by process, update type and site, how many different SIDs they touched, and how those split between odd and even.

## Evidence and work order

### Grade every finding

Use these grades for new findings. They are not meant for re-scoring conclusions the team has already reached.

| Grade | What it requires |
| --- | --- |
| Proven | Timing, size, comparison and mechanism all hold, and the effect ended when the cause was removed |
| Likely | Timing, size, comparison and mechanism hold, but nothing has reversed it yet |
| Correlated | Timing fits, but the comparison or mechanism is missing |
| Rejected | A comparison job or quiet Saturday moved just as much |
| Unexplained | Tested and no cause found. List what was ruled out |

- **Timing:** the change came before the slowdown.
- **Size:** more of the cause goes with more slowdown, and the amount is plausible.
- **Comparison:** jobs or weeks without the cause did not slow.
- **Mechanism:** you can point to the code path, setting or shared resource, and the job actually uses it.

### Order of work

1. **Read the team’s existing work.** Go through the notes, job groups, known dependencies and the earlier report. List which ideas here are already answered, and skip them.
2. **Ask early for what takes time.** Request Grafana details and agree Distribution limits with their owners.
3. **Check the data.** Convert Eastern time, find renamed jobs and duplicate rows, and restrict runs to the last five years. Look for negative run times and exact 60-minute shifts.
4. **Start the Distribution capture.** Prepare the windows, then have the team pull them outside trading hours. Include 28 December if possible, before about 4 January.
5. **Label the system.** Give each host a site and role, each report its process, and each job the NAS folders it uses.
6. **List job changes.** Find new, stopped and moved jobs, so later results are not skewed by them.
7. **Extend the Jira and release work.** Add the second check where a match is borderline. Then list the slowdowns with no matching ticket, which is where the other ideas help most.
8. **Run the scans that need no new data.** Cover neighbours, growth, first and last appearance, clock states, job links, short jobs, odd runs, the calculation manager and the site flip.
9. **Classify the 20 most costly jobs by shape.** Rank by extra minutes per run multiplied by runs per week, not by percentage. Give priority to jobs that delay others. Build the weekly view for the last eight weeks and check it against known incidents.
10. **Ask narrowly for logs.** Only for slowdowns that remain unexplained, one service and one day at a time.
11. **Trace the top five.** Follow each to a mechanism, propose a fix and predict the time saved. Compare the prediction with the result afterwards.

### Report each finding in this format

```
Job and process:
Host(s):
Shape and start date:
Size: normal minutes, slow minutes, runs per week, extra minutes per week
Cause and grade:
Evidence: timing / size / comparison / mechanism
Ruled out, and how:
Tickets or commits:
Proposed fix, and minutes it should save:
What would change this conclusion:
```

Finish with one summary table: extra minutes per week by cause type, including Unexplained. That total shows which connection is worth building next.

## Look these up yourself

The exports, repositories and job history should answer these. Come back to the team only if one blocks a real finding.

1. Which hosts are hubs and which are relays, at each site? Check the exported configuration.
2. When was the Toronto to New Jersey flip, and which jobs moved? The host names in the job history show it.
3. Did the moved jobs use the New Jersey NAS drive or Toronto’s? Check the file paths in the configuration.
4. Is a run time recorded for each report inside the calculation manager, or only for the process?
5. Does Distribution store both the original time and the applied time?
