# Readable user docs for people with ADHD, dyslexia or no money background

Researched 2026-12-14: 28 sources fetched, 25 claims checked by three verifiers each, none refuted. This note keeps
the findings that survived, as rules for the guide in `site/`.

## Rules

| Rule | Target | Sources |
| --- | --- | --- |
| Answer first | Open each page with what it's for, in plain words, then go from main points to detail | [COGA 4.3.4, 4.4.8][coga], [NN/g F-pattern][f], [GOV.UK structure][gs] |
| Headings carry the page | Descriptive headings that start with the key words; readers scan headings, then dip in ("layer cake") | [NN/g scanning][scan], [NN/g F-pattern][f] |
| Headings are tasks or statements | "Cover a category that went over", not "Went over?" | [GOV.UK structure][gs] |
| Short sentences | One point each; split anything over about 25 words | [GOV.UK language][gl] |
| Short paragraphs | One topic; 5 sentences or fewer; under about 50 words | [COGA 4.4.5][coga], [GOV.UK language][gl] |
| Steps are numbered | One action per step, obvious ones included; an if/then table when steps depend on something | [COGA 4.4.9][coga] |
| Reading level | About 9 years of schooling; where a topic can't get that simple, add a summary or a picture | [WCAG 3.1.5][rl] |
| Define money words | Explain a term where it first appears, or link a glossary | [WCAG 3.1.3][uw] |
| Fold only the optional | Collapsible sections hold detail few readers need, never what most must see | [NN/g accordions][acc], [NN/g complex content][acc2], [GOV.UK accordion][ga] |
| WCAG isn't enough | Use COGA as the main guide for cognitive accessibility | [WCAG][wcag], [COGA][coga] |

The number targets are house rules of thumb from W3C and GOV.UK, not tested thresholds.

## Not settled

No claims survived checking for these, so they're open:

- How to split the guide by kind of page (tutorial, how-to, reference, explanation; [Diátaxis](https://diataxis.fr/)), and when a page is too long.
- Whether a playful voice, worked examples or illustrations help understanding, or only engagement.
- Whether annotated screenshots and GIFs help or distract readers with attention difficulties.
- Readability scores as a check, against short tests with neurodivergent readers.

[coga]: https://www.w3.org/TR/coga-usable
[f]: https://www.nngroup.com/articles/F-shaped-pattern-reading-web-content/
[scan]: https://www.nngroup.com/articles/text-scanning-patterns-eyetracking/
[gs]: https://guidance.publishing.service.gov.uk/writing-to-gov-uk-standards/writing-guidelines/clear-structure/
[gl]: https://guidance.publishing.service.gov.uk/writing-to-gov-uk-standards/writing-guidelines/clear-language/
[rl]: https://www.w3.org/WAI/WCAG21/Understanding/reading-level
[uw]: https://www.w3.org/WAI/WCAG22/Understanding/unusual-words.html
[acc]: https://www.nngroup.com/articles/accordions-on-desktop/
[acc2]: https://www.nngroup.com/articles/accordions-complex-content/
[ga]: https://design-system.service.gov.uk/components/accordion
[wcag]: https://w3.org/TR/WCAG/
