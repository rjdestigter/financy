# Comparing with the Mac app's engine

`tests/golden/forecast-*.json` holds what the Swift engine forecasts for made-up households. This is how it's made, and how
to find out where the two differ. It needs Swift, so the checks don't run it.

```bash
cd web
mkdir -p /tmp/households
python3 tools/mac-engine/households.py 1 1500 /tmp/households src/sample/household.json   # seed, how many, where, categories from
swift run --package-path tools/mac-engine MacForecast /tmp/households/jobs.json /tmp/households/out.json
node tools/mac-engine/compare.ts /tmp/households/jobs.json /tmp/households/out.json
node tools/mac-engine/compare.ts /tmp/households/jobs.json /tmp/households/out.json --keep 60   # writes the golden file
```

`MacForecast` leaves out what later phases bring: worked-out pay, bills that came, budget plans and the retirement plan.

## Where they differ on purpose

The Mac engine has these wrong, by the specification or by its own schedule. Of 1,500 households about 1 in 6 has one, and
the golden file leaves those out. `tests/forecast.test.ts` checks each by example.

| | Here | Mac |
|---|---|---|
| #485 | A transfer that has left one account's balance arrives in the other | It's lost until the other's balance is updated |
| | One matched to a row that shows only the account it left arrives too | It's lost the same way |
| #502 | A card payment in a balance dated ahead of today reaches the card on its day | It never does |
| #484 | A scheduled charge from after a card's statement closed goes on the next statement | It goes on the closed one |
| | A card paid from another card is paid on through it | Only when it comes first in the list |
| | A card payment due on a weekend, in the balance of the Friday it moved back to, stays paid | It's taken again on Saturday |
| | Of two charges of one item on one date, neither's card payment can be moved | One can, when the other is paid already or covered by a credit |
| | Two extra mortgage payments of one plan on the payoff day each take their own amount | Both take the first one's |
| | A mortgage with nothing owed is paid off | Payments go on |

One is copied from the Mac though the specification says otherwise: a withdrawal that has to leave a set amount after tax
can be a cent more than the least that would do. It would make twice as many households differ, and hide what matters.
