FROM golang:1.26-bookworm AS build

WORKDIR /src
COPY . .

RUN go mod tidy \
 && CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /adapter .

FROM gcr.io/distroless/static-debian12:nonroot

COPY --from=build /adapter /adapter

ENV PORT=8080
EXPOSE 8080
ENTRYPOINT ["/adapter"]
