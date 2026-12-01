# bidama-saishikou

saishikou (再試行): retrying — call a step that can fail for a moment again, with a bounded count, a doubling pause and the kinds worth retrying

saishikou (再試行): a blue bidama: retrying — call a step that can fail for a moment again, with a bounded count, a doubling pause and the kinds worth retrying

## Use

In a project's Bluefile:

```
source("bidama-saishikou", "github:pleme-io/bidama-saishikou", "bidamas")
```

Then run `blue lock .` and load it from a `.b` file:

```
use("saishikou", ...)
```

## Develop

```
nix flake check
BLUE_PATH=bidamas blue test bidamas/saishikou/saishikou.b
```

`nix flake update blue` takes a new blue.

## History

Split from pleme-io/blue's `bidamas/saishikou` with its history.
