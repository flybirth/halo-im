package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/gorilla/websocket"
	"github.com/redis/go-redis/v9"
)

const (
	keyPrefix             = "linkx:android-push:"
	defaultStream         = "linkx:android-push:events"
	defaultGroup          = "android-push-gateway"
	defaultPubSub         = "linkx:android-push:deliver"
	protocolVersion       = 1
	websocketReadTimeout  = 90 * time.Second
	websocketWriteTimeout = 10 * time.Second
)

type config struct {
	Listen       string
	RedisAddress string
	RedisUser    string
	RedisPass    string
	RedisDB      int
	Stream       string
	Group        string
	Consumer     string
	PubSub       string
	PendingTTL   time.Duration
	MaxPending   int64
}

type pushEvent struct {
	Version          int             `json:"version"`
	EventID          string          `json:"event_id"`
	EventType        string          `json:"event_type"`
	UserID           string          `json:"user_id"`
	MessageID        string          `json:"message_id,omitempty"`
	ConversationID   string          `json:"conversation_id,omitempty"`
	ConversationType int32           `json:"conversation_type,omitempty"`
	SenderID         string          `json:"sender_id,omitempty"`
	GroupID          string          `json:"group_id,omitempty"`
	Title            string          `json:"title,omitempty"`
	Body             string          `json:"body,omitempty"`
	ContentType      int32           `json:"content_type,omitempty"`
	CallAction       int             `json:"call_action,omitempty"`
	Signal           json.RawMessage `json:"signal,omitempty"`
	SentAt           int64           `json:"sent_at"`
	ExpiresAt        int64           `json:"expires_at"`
}

type envelope struct {
	Type     string     `json:"type"`
	Protocol int        `json:"protocol,omitempty"`
	Event    *pushEvent `json:"event,omitempty"`
	Time     int64      `json:"time,omitempty"`
}

type authFrame struct {
	Type     string `json:"type"`
	Token    string `json:"token"`
	DeviceID string `json:"device_id"`
	Protocol int    `json:"protocol"`
}

type clientFrame struct {
	Type    string `json:"type"`
	EventID string `json:"event_id"`
	Time    int64  `json:"time"`
}

type tokenRecord struct {
	UserID    string `json:"user_id"`
	DeviceID  string `json:"device_id"`
	ExpiresAt int64  `json:"expires_at"`
}

type client struct {
	deviceID string
	userID   string
	conn     *websocket.Conn
	writeMu  sync.Mutex
}

func (c *client) write(value any) error {
	c.writeMu.Lock()
	defer c.writeMu.Unlock()
	_ = c.conn.SetWriteDeadline(time.Now().Add(websocketWriteTimeout))
	return c.conn.WriteJSON(value)
}

func (c *client) ping() error {
	c.writeMu.Lock()
	defer c.writeMu.Unlock()
	deadline := time.Now().Add(websocketWriteTimeout)
	_ = c.conn.SetWriteDeadline(deadline)
	return c.conn.WriteControl(websocket.PingMessage, nil, deadline)
}

type server struct {
	cfg      config
	rdb      *redis.Client
	log      *slog.Logger
	upgrader websocket.Upgrader
	mu       sync.RWMutex
	clients  map[string]*client
}

func main() {
	cfg := loadConfig()
	logger := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	rdb := redis.NewClient(&redis.Options{
		Addr: cfg.RedisAddress, Username: cfg.RedisUser, Password: cfg.RedisPass, DB: cfg.RedisDB,
		DialTimeout: 5 * time.Second, ReadTimeout: 35 * time.Second, WriteTimeout: 5 * time.Second,
	})
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	if err := rdb.Ping(ctx).Err(); err != nil {
		logger.Error("redis unavailable", "error", err)
		os.Exit(1)
	}
	s := &server{
		cfg: cfg, rdb: rdb, log: logger, clients: make(map[string]*client),
		upgrader: websocket.Upgrader{HandshakeTimeout: 8 * time.Second, CheckOrigin: func(*http.Request) bool { return true }},
	}
	if err := s.ensureConsumerGroup(ctx); err != nil {
		logger.Error("cannot create stream consumer group", "error", err)
		os.Exit(1)
	}
	go s.consume(ctx)
	go s.subscribe(ctx)
	go s.retryConnected(ctx)

	mux := http.NewServeMux()
	mux.HandleFunc("/health", s.health)
	mux.HandleFunc("/ws", s.websocket)
	httpServer := &http.Server{Addr: cfg.Listen, Handler: mux, ReadHeaderTimeout: 8 * time.Second}
	go func() {
		logger.Info("android push gateway listening", "address", cfg.Listen, "consumer", cfg.Consumer)
		if err := httpServer.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			logger.Error("http server stopped", "error", err)
			stop()
		}
	}()
	<-ctx.Done()
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	_ = httpServer.Shutdown(shutdownCtx)
	rdb.Close()
}

func loadConfig() config {
	host, _ := os.Hostname()
	return config{
		Listen: env("ANDROID_PUSH_LISTEN", ":8080"), RedisAddress: env("REDIS_ADDRESS", "redis:6379"),
		RedisUser: os.Getenv("REDIS_USERNAME"), RedisPass: os.Getenv("REDIS_PASSWORD"), RedisDB: envInt("REDIS_DB", 0),
		Stream: env("ANDROID_PUSH_STREAM", defaultStream), Group: env("ANDROID_PUSH_GROUP", defaultGroup),
		Consumer: env("ANDROID_PUSH_CONSUMER", host+"-"+strconv.Itoa(os.Getpid())), PubSub: env("ANDROID_PUSH_PUBSUB", defaultPubSub),
		PendingTTL: time.Duration(envInt("ANDROID_PUSH_PENDING_DAYS", 7)) * 24 * time.Hour,
		MaxPending: int64(envInt("ANDROID_PUSH_MAX_PENDING", 500)),
	}
}

func env(key, fallback string) string {
	if value := strings.TrimSpace(os.Getenv(key)); value != "" {
		return value
	}
	return fallback
}
func envInt(key string, fallback int) int {
	value, err := strconv.Atoi(os.Getenv(key))
	if err == nil {
		return value
	}
	return fallback
}

func (s *server) health(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
	defer cancel()
	if err := s.rdb.Ping(ctx).Err(); err != nil {
		http.Error(w, "redis unavailable", http.StatusServiceUnavailable)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(map[string]any{
		"status":            "ok",
		"connected_clients": s.connectedClientCount(),
	})
}

func (s *server) websocket(w http.ResponseWriter, r *http.Request) {
	conn, err := s.upgrader.Upgrade(w, r, nil)
	if err != nil {
		return
	}
	defer conn.Close()
	_ = conn.SetReadDeadline(time.Now().Add(10 * time.Second))
	var auth authFrame
	if err := conn.ReadJSON(&auth); err != nil || auth.Type != "auth" || auth.Protocol != protocolVersion {
		s.log.Warn("android push websocket rejected", "reason", "invalid_auth_frame")
		_ = conn.WriteControl(websocket.CloseMessage, websocket.FormatCloseMessage(4400, "invalid auth frame"), time.Now().Add(time.Second))
		return
	}
	record, err := s.authenticate(r.Context(), auth.Token, auth.DeviceID)
	if err != nil {
		s.log.Warn("android push websocket rejected", "device_id", auth.DeviceID, "reason", "unauthorized")
		_ = conn.WriteControl(websocket.CloseMessage, websocket.FormatCloseMessage(4401, "unauthorized"), time.Now().Add(time.Second))
		return
	}
	c := &client{deviceID: record.DeviceID, userID: record.UserID, conn: conn}
	s.replaceClient(c)
	s.log.Info("android push websocket authenticated", "device_id", c.deviceID, "user_id", c.userID, "connected_clients", s.connectedClientCount())
	defer func() {
		s.removeClient(c)
		s.log.Info("android push websocket disconnected", "device_id", c.deviceID, "user_id", c.userID, "connected_clients", s.connectedClientCount())
	}()
	refreshReadDeadline := func() error {
		return conn.SetReadDeadline(time.Now().Add(websocketReadTimeout))
	}
	conn.SetPingHandler(func(appData string) error {
		if err := refreshReadDeadline(); err != nil {
			return err
		}
		return conn.WriteControl(websocket.PongMessage, []byte(appData), time.Now().Add(5*time.Second))
	})
	conn.SetPongHandler(func(string) error { return refreshReadDeadline() })
	_ = refreshReadDeadline()
	if err := c.write(envelope{Type: "ready", Protocol: protocolVersion, Time: time.Now().UnixMilli()}); err != nil {
		return
	}
	if err := s.replayPending(r.Context(), c); err != nil {
		s.log.Warn("pending replay failed", "device_id", c.deviceID, "error", err)
	}

	for {
		var frame clientFrame
		if err := conn.ReadJSON(&frame); err != nil {
			s.log.Info("android push websocket read ended", "device_id", c.deviceID, "user_id", c.userID, "error", err)
			return
		}
		_ = refreshReadDeadline()
		switch frame.Type {
		case "ack":
			if validID(frame.EventID) {
				_ = s.ack(r.Context(), c.deviceID, frame.EventID)
			}
		case "ping":
			if err := c.write(envelope{Type: "pong", Time: frame.Time}); err != nil {
				return
			}
		}
	}
}

func (s *server) connectedClientCount() int {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return len(s.clients)
}

func (s *server) authenticate(ctx context.Context, token, deviceID string) (*tokenRecord, error) {
	if len(token) < 40 || !validDeviceID(deviceID) {
		return nil, errors.New("invalid credentials")
	}
	sum := sha256.Sum256([]byte(token))
	raw, err := s.rdb.Get(ctx, keyPrefix+"token:"+hex.EncodeToString(sum[:])).Bytes()
	if err != nil {
		return nil, err
	}
	var record tokenRecord
	if json.Unmarshal(raw, &record) != nil || record.DeviceID != deviceID || record.UserID == "" || record.ExpiresAt <= time.Now().Unix() {
		return nil, errors.New("expired credentials")
	}
	owner, err := s.rdb.HGet(ctx, keyPrefix+"device:"+deviceID, "user_id").Result()
	if err != nil || owner != record.UserID {
		return nil, errors.New("device revoked")
	}
	return &record, nil
}

func (s *server) replaceClient(c *client) {
	s.mu.Lock()
	old := s.clients[c.deviceID]
	s.clients[c.deviceID] = c
	s.mu.Unlock()
	if old != nil {
		_ = old.conn.Close()
	}
}

func (s *server) removeClient(c *client) {
	s.mu.Lock()
	if s.clients[c.deviceID] == c {
		delete(s.clients, c.deviceID)
	}
	s.mu.Unlock()
}

func (s *server) ensureConsumerGroup(ctx context.Context) error {
	err := s.rdb.XGroupCreateMkStream(ctx, s.cfg.Stream, s.cfg.Group, "0").Err()
	if err != nil && !strings.Contains(err.Error(), "BUSYGROUP") {
		return err
	}
	return nil
}

func (s *server) consume(ctx context.Context) {
	for ctx.Err() == nil {
		s.claimStale(ctx)
		streams, err := s.rdb.XReadGroup(ctx, &redis.XReadGroupArgs{Group: s.cfg.Group, Consumer: s.cfg.Consumer, Streams: []string{s.cfg.Stream, ">"}, Count: 100, Block: 5 * time.Second}).Result()
		if err != nil && !errors.Is(err, redis.Nil) && ctx.Err() == nil {
			s.log.Warn("stream read failed", "error", err)
			time.Sleep(time.Second)
			continue
		}
		for _, stream := range streams {
			for _, message := range stream.Messages {
				if err := s.consumeEvent(ctx, message); err != nil {
					s.log.Warn("event dispatch failed", "stream_id", message.ID, "error", err)
					continue
				}
				_ = s.rdb.XAck(ctx, s.cfg.Stream, s.cfg.Group, message.ID).Err()
			}
		}
	}
}

func (s *server) claimStale(ctx context.Context) {
	messages, _, err := s.rdb.XAutoClaim(ctx, &redis.XAutoClaimArgs{
		Stream: s.cfg.Stream, Group: s.cfg.Group, Consumer: s.cfg.Consumer,
		MinIdle: 30 * time.Second, Start: "0-0", Count: 100,
	}).Result()
	if err != nil && !errors.Is(err, redis.Nil) {
		s.log.Warn("stale stream claim failed", "error", err)
		return
	}
	for _, message := range messages {
		if err := s.consumeEvent(ctx, message); err != nil {
			s.log.Warn("claimed event dispatch failed", "stream_id", message.ID, "error", err)
			continue
		}
		_ = s.rdb.XAck(ctx, s.cfg.Stream, s.cfg.Group, message.ID).Err()
	}
}

func (s *server) consumeEvent(ctx context.Context, message redis.XMessage) error {
	raw := fmt.Sprint(message.Values["event"])
	var event pushEvent
	if err := json.Unmarshal([]byte(raw), &event); err != nil {
		return err
	}
	if !validID(event.EventID) || event.UserID == "" || event.ExpiresAt <= time.Now().UnixMilli() {
		return nil
	}
	devices, err := s.rdb.SMembers(ctx, keyPrefix+"user:"+event.UserID+":devices").Result()
	if err != nil {
		return err
	}
	for _, deviceID := range devices {
		owner, err := s.rdb.HGet(ctx, keyPrefix+"device:"+deviceID, "user_id").Result()
		if err != nil || owner != event.UserID {
			_ = s.rdb.SRem(ctx, keyPrefix+"user:"+event.UserID+":devices", deviceID).Err()
			continue
		}
		if err := s.storePending(ctx, deviceID, raw, event); err != nil {
			return err
		}
		payload, _ := json.Marshal(struct {
			DeviceID string    `json:"device_id"`
			Event    pushEvent `json:"event"`
		}{deviceID, event})
		_ = s.rdb.Publish(ctx, s.cfg.PubSub, payload).Err()
	}
	return nil
}

func (s *server) storePending(ctx context.Context, deviceID, raw string, event pushEvent) error {
	zkey, hkey := keyPrefix+"pending:"+deviceID, keyPrefix+"pending-data:"+deviceID
	pipe := s.rdb.TxPipeline()
	pipe.ZAdd(ctx, zkey, redis.Z{Score: float64(event.SentAt), Member: event.EventID})
	pipe.HSet(ctx, hkey, event.EventID, raw)
	pipe.Expire(ctx, zkey, s.cfg.PendingTTL)
	pipe.Expire(ctx, hkey, s.cfg.PendingTTL)
	if _, err := pipe.Exec(ctx); err != nil {
		return err
	}
	count, _ := s.rdb.ZCard(ctx, zkey).Result()
	if count > s.cfg.MaxPending {
		old, _ := s.rdb.ZRange(ctx, zkey, 0, count-s.cfg.MaxPending-1).Result()
		if len(old) > 0 {
			p := s.rdb.TxPipeline()
			p.ZRem(ctx, zkey, stringSlice(old)...)
			p.HDel(ctx, hkey, old...)
			_, _ = p.Exec(ctx)
		}
	}
	return nil
}

func stringSlice(values []string) []interface{} {
	result := make([]interface{}, len(values))
	for i, value := range values {
		result[i] = value
	}
	return result
}

func (s *server) subscribe(ctx context.Context) {
	sub := s.rdb.Subscribe(ctx, s.cfg.PubSub)
	defer sub.Close()
	for message := range sub.Channel() {
		var delivery struct {
			DeviceID string    `json:"device_id"`
			Event    pushEvent `json:"event"`
		}
		if json.Unmarshal([]byte(message.Payload), &delivery) != nil {
			continue
		}
		s.mu.RLock()
		c := s.clients[delivery.DeviceID]
		s.mu.RUnlock()
		if c != nil {
			_ = c.write(envelope{Type: "event", Protocol: protocolVersion, Event: &delivery.Event})
		}
	}
}

func (s *server) replayPending(ctx context.Context, c *client) error {
	ids, err := s.rdb.ZRange(ctx, keyPrefix+"pending:"+c.deviceID, 0, -1).Result()
	if err != nil {
		return err
	}
	if len(ids) == 0 {
		return nil
	}
	values, err := s.rdb.HMGet(ctx, keyPrefix+"pending-data:"+c.deviceID, ids...).Result()
	if err != nil {
		return err
	}
	for index, value := range values {
		if value == nil {
			_ = s.ack(ctx, c.deviceID, ids[index])
			continue
		}
		var event pushEvent
		if json.Unmarshal([]byte(fmt.Sprint(value)), &event) != nil || event.ExpiresAt <= time.Now().UnixMilli() {
			_ = s.ack(ctx, c.deviceID, ids[index])
			continue
		}
		if err := c.write(envelope{Type: "event", Protocol: protocolVersion, Event: &event}); err != nil {
			return err
		}
	}
	return nil
}

func (s *server) retryConnected(ctx context.Context) {
	ticker := time.NewTicker(25 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			s.mu.RLock()
			clients := make([]*client, 0, len(s.clients))
			for _, c := range s.clients {
				clients = append(clients, c)
			}
			s.mu.RUnlock()
			for _, c := range clients {
				if err := c.ping(); err != nil {
					s.log.Warn("android push websocket ping failed", "device_id", c.deviceID, "user_id", c.userID, "error", err)
					_ = c.conn.Close()
					continue
				}
				if err := c.write(envelope{Type: "pong", Time: time.Now().UnixMilli()}); err != nil {
					s.log.Warn("android push application heartbeat failed", "device_id", c.deviceID, "user_id", c.userID, "error", err)
					_ = c.conn.Close()
					continue
				}
				replayCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
				_ = s.replayPending(replayCtx, c)
				cancel()
			}
		}
	}
}

func (s *server) ack(ctx context.Context, deviceID, eventID string) error {
	pipe := s.rdb.TxPipeline()
	pipe.ZRem(ctx, keyPrefix+"pending:"+deviceID, eventID)
	pipe.HDel(ctx, keyPrefix+"pending-data:"+deviceID, eventID)
	_, err := pipe.Exec(ctx)
	return err
}

func validID(value string) bool {
	if len(value) < 8 || len(value) > 160 {
		return false
	}
	for _, r := range value {
		if !(r == '-' || r == '_' || r == ':' || r == '.' || r >= '0' && r <= '9' || r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z') {
			return false
		}
	}
	return true
}
func validDeviceID(value string) bool { return len(value) >= 16 && len(value) <= 96 && validID(value) }
