package domain

import "time"

const (
	OpUpsert = "upsert"
	OpDelete = "delete"

	StatusApplied   = "applied"
	StatusDuplicate = "duplicate"
	StatusConflict  = "conflict"
)

type TaskItem struct {
	ID        string    `json:"id"`
	Title     string    `json:"title"`
	Status    string    `json:"status"`
	Version   int64     `json:"version"`
	Seq       int64     `json:"seq"`
	UpdatedAt time.Time `json:"updated_at"`
	Deleted   bool      `json:"deleted"`
}

type Mutation struct {
	MutationID    string `json:"mutation_id"`
	ItemID        string `json:"item_id"`
	Operation     string `json:"operation"`
	ClientVersion int64  `json:"client_version"`
	Title         string `json:"title,omitempty"`
	Status        string `json:"status,omitempty"`
}

type PushRequest struct {
	Mutations []Mutation `json:"mutations"`
}

type PushResult struct {
	MutationID string    `json:"mutation_id"`
	ItemID     string    `json:"item_id"`
	Outcome    string    `json:"outcome"`
	Reason     string    `json:"reason,omitempty"`
	ServerItem *TaskItem `json:"server_item,omitempty"`
}

type PushResponse struct {
	Results []PushResult `json:"results"`
	Cursor  int64        `json:"cursor"`
}

type PullResponse struct {
	Items      []TaskItem `json:"items"`
	NextCursor int64      `json:"next_cursor"`
	HasMore    bool       `json:"has_more"`
}
