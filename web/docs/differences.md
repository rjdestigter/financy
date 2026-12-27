# Compared with the old Mac app

Financy began as an app for the Mac, written in Swift. Its code is gone from here: its last version is in the repository's
history, and its last release is 0.7. What its engine made of made-up households and schedules was recorded first, and the
checks compare this version with that:

| In `tests/golden` | Holds |
|---|---|
| `engine.json` | 420 schedules' days, every province's holidays from 2024 to 2040, and how amounts read |
| `demo-balances.json`, `forecast-demo.json` | The sample household's balances and forecast |
| `forecast-made-up.json` | The forecasts of made-up households |
| `json-layout.json` | How it lays out a file |

They can't be made again. In the code and the checks, "the Mac app" is that one.

## Where they differ on purpose

The Mac app's engine has these wrong, by the specification or by its own schedule. Of 1,500 made-up households about 1 in 6 had
one, and `forecast-made-up.json` holds 60 of the others. `tests/forecast.test.ts` checks each by example.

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
