FROM golang:1.26-bookworm AS build

WORKDIR /src
COPY . .

# `go mod tidy` runs inside the image because no go.sum is committed: the
# versions in go.mod are exact, so tidy resolves the graph without upgrading
# anything, and it writes the go.sum this build needs.
# go.sum is committed, so the module graph is already resolved: `go mod
# download` fetches exactly the pinned versions. `go mod tidy` would re-resolve
# the whole graph (including test-only dependencies of dependencies) over the
# network, and a single "unexpected EOF" from the module proxy fails the build.
RUN go mod download \
 && CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /adapter .

FROM gcr.io/distroless/static-debian12:nonroot

COPY --from=build /adapter /adapter

ENV PORT=8080
EXPOSE 8080
ENTRYPOINT ["/adapter"]
