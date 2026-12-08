# Database engine track — Track A client driver image.
#
# The runner is a plain libpq client. It is built once and used against both
# engines, so client version and client behaviour are constants across the
# comparison rather than variables.
FROM golang:1.26-bookworm AS build

WORKDIR /src

# Source must be present before `go mod tidy`: with only go.mod in the tree,
# tidy sees no imports and removes the requirement, leaving go.sum empty and the
# build failing with "missing go.sum entry". Correctness over layer caching here.
COPY . .
RUN go mod tidy

# CGO off: the driver must not depend on the host's libpq, otherwise the two
# engines could end up measured through two different client libraries.
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /dbrunner .

FROM gcr.io/distroless/static-debian12:nonroot

COPY --from=build /dbrunner /dbrunner

ENTRYPOINT ["/dbrunner"]
