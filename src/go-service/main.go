package main

import (
	"encoding/json"
	"log"
	"net/http"
	"os"
	"strings"
)

// greeting is pure so it can be unit-tested without starting a server.
func greeting(name string) string {
	name = strings.TrimSpace(name)
	if name == "" {
		return "Hello, stranger!"
	}
	return "Hello, " + name + "!"
}

type greetResponse struct {
	Message string `json:"message"`
}

func router() http.Handler {
	mux := http.NewServeMux()

	mux.HandleFunc("GET /health", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, map[string]string{"status": "ok", "service": "go-service"})
	})

	mux.HandleFunc("GET /api/greet/{name}", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, greetResponse{Message: greeting(r.PathValue("name"))})
	})

	return mux
}

func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

func main() {
	addr := ":" + envOr("PORT", "8082")
	log.Printf("go-service listening on %s", addr)
	if err := http.ListenAndServe(addr, router()); err != nil {
		log.Fatal(err)
	}
}

func envOr(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}
