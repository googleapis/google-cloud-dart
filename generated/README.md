# Generated packages

This directory contains Google Cloud API packages that are automatically
generated from API descriptions using
[Librarian](https://github.com/googleapis/librarian).

## Releasing and Updating

To update Librarian or API sources, regenerate packages, or create a release,
see the step-by-step process in [RELEASING.md](RELEASING.md).

## Offboarding a Package

When an API or package is decommissioned, run `librarian offboard` from the
repository root:

```bash
V=$(go run github.com/googleapis/librarian/cmd/librarian@latest config get version)
go run github.com/googleapis/librarian/cmd/librarian@${V} offboard <package_name>
```

You can pass either a package name (for example,
`google_cloud_secretmanager_v1`) or an API path (for example,
`google/cloud/secretmanager/v1`).

`librarian offboard` marks the package with `offboarded: true` in
`librarian.yaml`, removes obsolete API and generation configuration, and tidies
`librarian.yaml`. In Dart, offboarded libraries are skipped by
`librarian generate`, `librarian bump`, and `librarian publish`.

## Local Development

### Regenerating from a locally modified Librarian

When developing changes in Librarian itself, clone
https://github.com/googleapis/librarian as a sibling directory to this repo,
make your changes, then build and run Librarian locally:

```bash
go -C ../librarian build -o ../librarian/librarian ./cmd/librarian
../librarian/librarian generate -all
```

