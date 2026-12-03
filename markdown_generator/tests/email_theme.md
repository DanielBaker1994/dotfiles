---
theme: executive
---
# Backfill update

Hi team,

Quick update on the **orders backfill**. The slow part is the join below; `orders.created_at` has no index.

```sql
SELECT o.id, o.total, c.email
FROM orders o
JOIN customers c ON c.id = o.customer_id
WHERE o.created_at >= '2026-11-01'  -- 4.2M rows
ORDER BY o.total DESC;
```

| Step | Owner | ETA |
|---|---|---|
| Add index | Dan | Thu |
| Re-run backfill | Priya | Fri |

> [!WARNING]
> Don't run this against prod before the index lands.

::: decision
We go with the index rather than partitioning.
:::

::: stats
- **38%** p95 latency
- **12** services
:::

- [x] reproduce on staging
- [ ] add index

```mermaid
flowchart LR
  A[orders] --> B[backfill] --> C[(warehouse)]
```

Thanks,
Dan — see [the runbook](https://example.com/runbook).
