---
title: Orders backfill runbook
theme: tokyo-night
toc: true
---

Status: <span class="badge ok">Shipped</span> · owner <span class="badge info">Data</span>

## Steps

```sql
SELECT o.id FROM orders o WHERE o.note = ']]>';  -- CDATA terminator inside code
```

```cpp
#include <iostream>
```

- [x] reproduce on staging
- [ ] add index[^1]

> [!CAUTION]
> Don't run against prod before the index lands.

::: {.decision title="Index, not partitioning"}
Cheaper, and reversible.
:::

## Reference

<details>
<summary>Why the join is slow</summary>

`orders.created_at` has no index; the planner scans 4.2M rows.

</details>

Backfill
: Re-writing every order row since 2026-11-01.

```mermaid
flowchart LR
  A[orders] --> B[backfill] --> C[(warehouse)]
```

Cost grows as $O(n \log n)$.

![remote logo](https://example.com/logo.png)

[^1]: `CREATE INDEX CONCURRENTLY` so writes keep flowing.
