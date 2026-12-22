export type Bindings = {
	DB: D1Database;
	FILES: R2Bucket;
	AI?: Ai | undefined;
	VECTORS?: Vectorize | undefined;
	APP_PASSCODE?: string | undefined;
};

export type EntryRow = {
	id: string;
	kind: string;
	parent_id: string | null;
	topic: string | null;
	title: string;
	body: string;
	extra: string;
	meta: string;
	position: number;
	created_at: number;
	updated_at: number;
	deleted_at?: number | null;
	inside?: number;
	files?: string;
	parent_title?: string | null;
	parent_kind?: string | null;
	grand_title?: string | null;
	links?: number;
	snippets?: number;
	tries?: string | null;
	lines?: string | null;
};
