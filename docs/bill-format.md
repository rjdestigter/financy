# Bill file format

One utility bill (power, gas, water, phone, internet) as JSON, for the Financy app to file on the recurring
item it belongs to. Drop one on the Import screen, or have Claude add the bill from its PDF through the Financy MCP server
(`docs/mcp.md`), which takes the same fields. Example: [example-bill.json](example-bill.json).

The recurring item needs a bill template first (Bills screen → Set up another bill). Each line is linked to the
template line with the same name, and the template's estimate is refitted from the bills.

| Field | Required | |
|---|---|---|
| `format` | yes | Always `"finances-bill"`. |
| `version` | yes | `1`. |
| `biller` | yes | The recurring item's name, e.g. `"Enmax"`. Case and punctuation don't matter. |
| `date` | yes | Statement date, `yyyy-mm-dd`. A bill with the same date replaces the earlier copy. |
| `from`, `to` | no | The days it covers (needed for per-day charges to be refitted). |
| `readings` | no | Use on each meter: `{"meter": "Electricity", "amount": 640}`. `meter` can be left out when the template has one meter. Left out, a meter's use is the `quantity` on its usage lines: the one they agree on, or the tiers of what you use added up, when delivery-type lines on the whole use agree with that. Otherwise give `readings`. |
| `lines` | yes | This bill's charges and credits, in dollars (below). |
| `total` | yes | The new charges on this bill. The lines must add up to it to the cent. Not a balance carried forward. |
| `source`, `note` | no | Where it came from, and anything worth keeping. |
| `document` | no | Through an assistant only: the full path of the bill's PDF on this computer; the app keeps a copy you can open from the bill. |

A line:

| Field | Required | |
|---|---|---|
| `name` | yes | Use the template line's name when it's that charge. |
| `line` | no | The template line when the name differs. `"Meter › Line"` picks between two meters' lines of the same name. |
| `amount` | yes | Dollars; negative for a credit. |
| `quantity`, `unit` | no | e.g. `640`, `"kWh"`. |

Lines that don't match a template line (a one-off fee, a roaming charge) are kept on the bill but left out of the
estimate for future bills.
