# Contributing

## Branching
`main` is always buildable and protected by review-by-PR. Work happens on short-lived branches:

| Prefix      | Use                                   |
|-------------|---------------------------------------|
| `feat/`     | new capability                        |
| `fix/`      | bug fix                               |
| `perf/`     | performance work                      |
| `docs/`     | documentation and specs               |
| `refactor/` | no behaviour change                   |
| `chore/`    | tooling, repo hygiene                 |

## Commits
[Conventional Commits](https://www.conventionalcommits.org/): `type(scope): summary`, imperative, <= 72 chars.
Scopes in use: `timeline`, `geometry`, `renderer`, `shaders`, `overlay`, `speech`, `demo`, `docs`.

## Pull requests
One logical change per PR, opened against `main`, squash-merged with the PR title as the commit message
(so the PR title must itself be a Conventional Commit). Describe what changed, why, and how it was verified.

## Verify before pushing
    swift build
    swift run ore-demo selftest

## Clean-room rule
This engine is an original implementation. Study and describe reference behaviour in `docs/`. Keep approved
public web artwork, font notices and source URLs together in [asset provenance](assets/reference/PROVENANCE.md).
Keep reference app source, shaders and binaries out of the repository.
