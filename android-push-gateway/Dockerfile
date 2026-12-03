FROM golang:1.24-alpine AS builder
WORKDIR /src
COPY go.mod go.sum* ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /android-push-gateway ./cmd/gateway

FROM alpine:3.21
RUN apk add --no-cache ca-certificates tzdata
COPY --from=builder /android-push-gateway /usr/local/bin/android-push-gateway
USER nobody
EXPOSE 8080
ENTRYPOINT ["android-push-gateway"]
