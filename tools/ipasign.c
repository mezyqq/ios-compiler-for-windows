/*
 * ipasign — ad-hoc подпись Mach-O (arm64) с entitlements. Замена `ldid -S` для Windows:
 * собирается обычным gcc (MSYS2), без openssl и libplist.
 *
 *   ipasign [-S[entitlements.plist]] [-M] [-I<identifier>] [-o out] <mach-o>
 *   ipasign -e <mach-o>    вывести entitlements
 *   ipasign -h <mach-o>    сведения о подписи
 *
 * Что делает: (пере)создаёт LC_CODE_SIGNATURE в конце __LINKEDIT: SuperBlob с CodeDirectory
 * (SHA-256, страницы по 4 КБ), пустыми Requirements, XML-entitlements и DER-entitlements
 * (нужны iOS 15+). Подпись ad-hoc (без сертификата) — iloader / Sideloadly / AltStore
 * переподписывают приложение своим Apple ID, TrollStore сохраняет entitlements из бинаря.
 * Понимает тонкие 64-битные Mach-O и fat (каждый 64-битный срез подписывается отдельно).
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define LC_SEGMENT_64 0x19
#define LC_CODE_SIGNATURE 0x1d
#define MH_MAGIC_64 0xfeedfacfu
#define MH_EXECUTE 2

static void die(const char *fmt, const char *arg) {
	fprintf(stderr, "ipasign: ");
	fprintf(stderr, fmt, arg ? arg : "");
	fputc('\n', stderr);
	exit(1);
}

/* ------------------------------------------------------------------ буфер */
typedef struct { uint8_t *p; size_t n, cap; } buf_t;

static void b_reserve(buf_t *b, size_t add) {
	if (b->n + add <= b->cap) return;
	size_t c = b->cap ? b->cap * 2 : 256;
	while (c < b->n + add) c *= 2;
	b->p = realloc(b->p, c);
	if (!b->p) die("нет памяти%s", NULL);
	b->cap = c;
}
static void b_put(buf_t *b, const void *d, size_t n) { b_reserve(b, n); memcpy(b->p + b->n, d, n); b->n += n; }
static void b_byte(buf_t *b, uint8_t v) { b_put(b, &v, 1); }
static void b_be32(buf_t *b, uint32_t v) { uint8_t x[4] = { v >> 24, v >> 16, v >> 8, v }; b_put(b, x, 4); }
static void b_be64(buf_t *b, uint64_t v) { b_be32(b, (uint32_t)(v >> 32)); b_be32(b, (uint32_t)v); }

static uint32_t rd32(const uint8_t *p) { return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; }
static uint64_t rd64(const uint8_t *p) { return rd32(p) | (uint64_t)rd32(p + 4) << 32; }
static void wr32(uint8_t *p, uint32_t v) { p[0] = v; p[1] = v >> 8; p[2] = v >> 16; p[3] = v >> 24; }
static void wr64(uint8_t *p, uint64_t v) { wr32(p, (uint32_t)v); wr32(p + 4, (uint32_t)(v >> 32)); }
static void put_be32(uint8_t *p, uint32_t v) { p[0] = v >> 24; p[1] = v >> 16; p[2] = v >> 8; p[3] = v; }

/* ------------------------------------------------------------------ SHA-256 */
typedef struct { uint32_t h[8]; uint64_t len; uint8_t blk[64]; size_t used; } sha256_t;

static const uint32_t K256[64] = {
	0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
	0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
	0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
	0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
	0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
	0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
	0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
	0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
};
#define ROR(x, n) (((x) >> (n)) | ((x) << (32 - (n))))

static void sha_block(sha256_t *s, const uint8_t *d) {
	uint32_t w[64], a, b, c, e, f, g, h, dd, t1, t2;
	for (int i = 0; i < 16; i++) w[i] = (uint32_t)d[i * 4] << 24 | d[i * 4 + 1] << 16 | d[i * 4 + 2] << 8 | d[i * 4 + 3];
	for (int i = 16; i < 64; i++) {
		uint32_t s0 = ROR(w[i - 15], 7) ^ ROR(w[i - 15], 18) ^ (w[i - 15] >> 3);
		uint32_t s1 = ROR(w[i - 2], 17) ^ ROR(w[i - 2], 19) ^ (w[i - 2] >> 10);
		w[i] = w[i - 16] + s0 + w[i - 7] + s1;
	}
	a = s->h[0]; b = s->h[1]; c = s->h[2]; dd = s->h[3]; e = s->h[4]; f = s->h[5]; g = s->h[6]; h = s->h[7];
	for (int i = 0; i < 64; i++) {
		t1 = h + (ROR(e, 6) ^ ROR(e, 11) ^ ROR(e, 25)) + ((e & f) ^ (~e & g)) + K256[i] + w[i];
		t2 = (ROR(a, 2) ^ ROR(a, 13) ^ ROR(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
		h = g; g = f; f = e; e = dd + t1; dd = c; c = b; b = a; a = t1 + t2;
	}
	s->h[0] += a; s->h[1] += b; s->h[2] += c; s->h[3] += dd; s->h[4] += e; s->h[5] += f; s->h[6] += g; s->h[7] += h;
}

static void sha256(const uint8_t *d, size_t n, uint8_t out[32]) {
	sha256_t s = { { 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 }, 0, { 0 }, 0 };
	size_t i = 0;
	for (; i + 64 <= n; i += 64) sha_block(&s, d + i);
	uint8_t tail[128] = { 0 };
	size_t r = n - i;
	memcpy(tail, d + i, r);
	tail[r] = 0x80;
	size_t tl = r + 1 + 8 <= 64 ? 64 : 128;
	uint64_t bits = (uint64_t)n * 8;
	for (int k = 0; k < 8; k++) tail[tl - 1 - k] = (uint8_t)(bits >> (k * 8));
	sha_block(&s, tail);
	if (tl == 128) sha_block(&s, tail + 64);
	for (int k = 0; k < 8; k++) put_be32(out + k * 4, s.h[k]);
}

/* ------------------------------------------------------------------ plist XML → дерево */
enum { P_DICT, P_ARRAY, P_STRING, P_INT, P_TRUE, P_FALSE, P_DATA };
typedef struct node {
	int type;
	char *str; size_t slen;        /* строка / ключ / данные */
	long long ival;
	struct node **kids; char **keys; size_t nkids;
} node_t;

static const char *X, *XEND; /* курсор парсера */

static void skip_ws(void) {
	for (;;) {
		while (X < XEND && (*X == ' ' || *X == '\t' || *X == '\r' || *X == '\n')) X++;
		if (XEND - X >= 4 && !strncmp(X, "<!--", 4)) {
			const char *e = strstr(X, "-->");
			if (!e) die("entitlements: незакрытый комментарий%s", NULL);
			X = e + 3;
		} else if (XEND - X >= 2 && (!strncmp(X, "<?", 2) || !strncmp(X, "<!", 2))) {
			const char *e = memchr(X, '>', XEND - X);
			if (!e) die("entitlements: битый XML%s", NULL);
			X = e + 1;
		} else return;
	}
}

/* читает тег: <name>, <name/> или </name>; возвращает имя в tag, флаги закрытия */
static void read_tag(char *tag, size_t cap, int *closing, int *selfclose) {
	skip_ws();
	if (X >= XEND || *X != '<') die("entitlements: ожидался тег%s", NULL);
	X++;
	*closing = 0; *selfclose = 0;
	if (*X == '/') { *closing = 1; X++; }
	size_t n = 0;
	while (X < XEND && *X != '>' && *X != '/' && *X != ' ' && *X != '\t' && *X != '\r' && *X != '\n') {
		if (n + 1 < cap) tag[n++] = *X;
		X++;
	}
	tag[n] = 0;
	while (X < XEND && *X != '>') { if (*X == '/') *selfclose = 1; X++; }
	if (X >= XEND) die("entitlements: битый тег%s", NULL);
	X++;
}

static char *read_text(const char *endtag, size_t *outlen) {
	const char *e = strstr(X, endtag);
	if (!e) die("entitlements: нет %s", endtag);
	char *s = malloc(e - X + 1);
	size_t n = 0;
	for (const char *p = X; p < e; p++) {
		if (*p != '&') { s[n++] = *p; continue; }
		const char *semi = memchr(p, ';', e - p);
		if (!semi) { s[n++] = *p; continue; }
		size_t L = semi - p;
		if (L == 4 && !strncmp(p, "&amp", 4)) s[n++] = '&';
		else if (L == 3 && !strncmp(p, "&lt", 3)) s[n++] = '<';
		else if (L == 3 && !strncmp(p, "&gt", 3)) s[n++] = '>';
		else if (L == 5 && !strncmp(p, "&quot", 5)) s[n++] = '"';
		else if (L == 5 && !strncmp(p, "&apos", 5)) s[n++] = '\'';
		else if (L > 2 && p[1] == '#') {
			unsigned long cp = p[2] == 'x' ? strtoul(p + 3, NULL, 16) : strtoul(p + 2, NULL, 10);
			if (cp < 0x80) s[n++] = (char)cp; /* entitlements на практике ASCII */
			else if (cp < 0x800) { s[n++] = 0xc0 | cp >> 6; s[n++] = 0x80 | (cp & 63); }
			else { s[n++] = 0xe0 | cp >> 12; s[n++] = 0x80 | ((cp >> 6) & 63); s[n++] = 0x80 | (cp & 63); }
		} else { memcpy(s + n, p, L + 1); n += L + 1; }
		p = semi;
	}
	s[n] = 0;
	X = e + strlen(endtag);
	*outlen = n;
	return s;
}

static int b64v(int c) {
	if (c >= 'A' && c <= 'Z') return c - 'A';
	if (c >= 'a' && c <= 'z') return c - 'a' + 26;
	if (c >= '0' && c <= '9') return c - '0' + 52;
	if (c == '+') return 62;
	if (c == '/') return 63;
	return -1;
}

static node_t *parse_value(void);

static node_t *parse_value_tag(const char *tag, int selfclose) {
	node_t *n = calloc(1, sizeof *n);
	size_t len;
	if (!strcmp(tag, "dict")) {
		n->type = P_DICT;
		if (selfclose) return n;
		for (;;) {
			char t[32]; int cl, sc;
			read_tag(t, sizeof t, &cl, &sc);
			if (cl && !strcmp(t, "dict")) break;
			if (strcmp(t, "key")) die("entitlements: в <dict> ожидался <key>, а не <%s>", t);
			char *key = sc ? strdup("") : read_text("</key>", &len);
			n->keys = realloc(n->keys, (n->nkids + 1) * sizeof *n->keys);
			n->kids = realloc(n->kids, (n->nkids + 1) * sizeof *n->kids);
			n->keys[n->nkids] = key;
			n->kids[n->nkids++] = parse_value();
		}
	} else if (!strcmp(tag, "array")) {
		n->type = P_ARRAY;
		if (selfclose) return n;
		for (;;) {
			skip_ws();
			if (XEND - X >= 8 && !strncmp(X, "</array>", 8)) { X += 8; break; }
			n->kids = realloc(n->kids, (n->nkids + 1) * sizeof *n->kids);
			n->kids[n->nkids++] = parse_value();
		}
	} else if (!strcmp(tag, "string")) {
		n->type = P_STRING;
		n->str = selfclose ? strdup("") : read_text("</string>", &n->slen);
	} else if (!strcmp(tag, "integer")) {
		n->type = P_INT;
		char *s = read_text("</integer>", &len);
		n->ival = strtoll(s, NULL, 0);
		free(s);
	} else if (!strcmp(tag, "true")) {
		n->type = P_TRUE;
		if (!selfclose) { char t[32]; int cl, sc; read_tag(t, sizeof t, &cl, &sc); }
	} else if (!strcmp(tag, "false")) {
		n->type = P_FALSE;
		if (!selfclose) { char t[32]; int cl, sc; read_tag(t, sizeof t, &cl, &sc); }
	} else if (!strcmp(tag, "data")) {
		n->type = P_DATA;
		char *s = selfclose ? strdup("") : read_text("</data>", &len);
		uint8_t *o = malloc(strlen(s) + 1);
		size_t on = 0; unsigned acc = 0; int bits = 0;
		for (char *p = s; *p; p++) {
			int v = b64v((unsigned char)*p);
			if (v < 0) continue;
			acc = acc << 6 | v; bits += 6;
			if (bits >= 8) { bits -= 8; o[on++] = (uint8_t)(acc >> bits); }
		}
		free(s);
		n->str = (char *)o; n->slen = on;
	} else die("entitlements: неподдерживаемый тип <%s>", tag);
	return n;
}

static node_t *parse_value(void) {
	char t[32]; int cl, sc;
	read_tag(t, sizeof t, &cl, &sc);
	if (cl) die("entitlements: неожиданный </%s>", t);
	return parse_value_tag(t, sc);
}

static node_t *parse_plist(const char *xml, size_t n) {
	X = xml; XEND = xml + n;
	char t[32]; int cl, sc;
	read_tag(t, sizeof t, &cl, &sc);
	if (!strcmp(t, "plist")) read_tag(t, sizeof t, &cl, &sc);
	node_t *root = parse_value_tag(t, sc);
	if (root->type != P_DICT) die("entitlements: корень должен быть <dict>%s", NULL);
	return root;
}

/* ------------------------------------------------------------------ DER (формат Apple) */
static void der_len(buf_t *b, size_t n) {
	if (n < 128) { b_byte(b, (uint8_t)n); return; }
	int k = 0; uint8_t t[8];
	while (n) { t[k++] = (uint8_t)n; n >>= 8; }
	b_byte(b, 0x80 | k);
	while (k) b_byte(b, t[--k]);
}
static void der_tlv(buf_t *b, uint8_t tag, const void *d, size_t n) { b_byte(b, tag); der_len(b, n); b_put(b, d, n); }

static const char **SORTKEYS;
static int key_cmp(const void *a, const void *b) {
	const char *x = SORTKEYS[*(const size_t *)a], *y = SORTKEYS[*(const size_t *)b];
	return strcmp(x, y);
}

static void der_value(buf_t *b, const node_t *n) {
	buf_t in = { 0 };
	switch (n->type) {
	case P_TRUE: { uint8_t v = 0xff; der_tlv(b, 0x01, &v, 1); return; }
	case P_FALSE: { uint8_t v = 0x00; der_tlv(b, 0x01, &v, 1); return; }
	case P_STRING: der_tlv(b, 0x0c, n->str, n->slen); return;
	case P_DATA: der_tlv(b, 0x04, n->str, n->slen); return;
	case P_INT: {
		uint8_t t[9]; int k = 0; long long v = n->ival;
		do { t[k++] = (uint8_t)v; v >>= 8; } while (!((v == 0 && !(t[k - 1] & 0x80)) || (v == -1 && (t[k - 1] & 0x80))));
		uint8_t r[9]; for (int i = 0; i < k; i++) r[i] = t[k - 1 - i];
		der_tlv(b, 0x02, r, k);
		return;
	}
	case P_ARRAY:
		for (size_t i = 0; i < n->nkids; i++) der_value(&in, n->kids[i]);
		der_tlv(b, 0x30, in.p, in.n);
		break;
	case P_DICT: {
		size_t *idx = malloc((n->nkids + 1) * sizeof *idx);
		for (size_t i = 0; i < n->nkids; i++) idx[i] = i;
		SORTKEYS = (const char **)n->keys;
		qsort(idx, n->nkids, sizeof *idx, key_cmp); /* CoreEntitlements ищет ключи двоичным поиском */
		for (size_t i = 0; i < n->nkids; i++) {
			buf_t kv = { 0 };
			der_tlv(&kv, 0x0c, n->keys[idx[i]], strlen(n->keys[idx[i]]));
			der_value(&kv, n->kids[idx[i]]);
			der_tlv(&in, 0x30, kv.p, kv.n);
			free(kv.p);
		}
		free(idx);
		der_tlv(b, 0xb0, in.p, in.n); /* [16] constructed */
		break;
	}
	}
	free(in.p);
}

static int entitled(const node_t *root, const char *key) {
	for (size_t i = 0; i < root->nkids; i++)
		if (!strcmp(root->keys[i], key)) return root->kids[i]->type == P_TRUE;
	return 0;
}

/* ------------------------------------------------------------------ файлы (UTF-8 пути и на Windows) */
#ifdef _WIN32
#include <windows.h>
#include <shellapi.h>
static FILE *xfopen(const char *path, const char *mode) {
	wchar_t wp[4096], wm[8];
	if (!MultiByteToWideChar(CP_UTF8, 0, path, -1, wp, 4096)) return NULL;
	MultiByteToWideChar(CP_UTF8, 0, mode, -1, wm, 8);
	return _wfopen(wp, wm);
}
static char **utf8_argv(int *argc) {
	wchar_t **wa = CommandLineToArgvW(GetCommandLineW(), argc);
	char **a = calloc(*argc + 1, sizeof *a);
	for (int i = 0; i < *argc; i++) {
		int n = WideCharToMultiByte(CP_UTF8, 0, wa[i], -1, NULL, 0, NULL, NULL);
		a[i] = malloc(n);
		WideCharToMultiByte(CP_UTF8, 0, wa[i], -1, a[i], n, NULL, NULL);
	}
	return a;
}
#else
#define xfopen fopen
#endif

static uint8_t *read_file(const char *path, size_t *n) {
	FILE *f = xfopen(path, "rb");
	if (!f) die("не открыть %s", path);
	fseek(f, 0, SEEK_END);
	long L = ftell(f);
	fseek(f, 0, SEEK_SET);
	uint8_t *d = malloc(L + 1);
	if (fread(d, 1, L, f) != (size_t)L) die("не прочитать %s", path);
	fclose(f);
	d[L] = 0;
	*n = (size_t)L;
	return d;
}

static size_t align(size_t v, size_t a) { return (v + a - 1) / a * a; }
static uint32_t be32(const uint8_t *p) { return (uint32_t)p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3]; }

/* ------------------------------------------------------------------ разбор Mach-O */
typedef struct {
	uint32_t filetype, ncmds, sizeofcmds;
	uint8_t *text, *linkedit, *cs;
	uint64_t min_sect;
} macho_t;

static void parse_macho(uint8_t *m, size_t len, const char *path, macho_t *h) {
	if (len < 32) die("%s: слишком маленький файл", path);
	if (rd32(m) != MH_MAGIC_64) die("%s: не 64-битный Mach-O", path);
	memset(h, 0, sizeof *h);
	h->filetype = rd32(m + 12); h->ncmds = rd32(m + 16); h->sizeofcmds = rd32(m + 20);
	h->min_sect = UINT64_MAX;
	if (32 + (size_t)h->sizeofcmds > len) die("%s: битые load commands", path);
	uint8_t *lc = m + 32;
	for (uint32_t i = 0; i < h->ncmds; i++) {
		uint32_t cmd = rd32(lc), size = rd32(lc + 4);
		if (size < 8 || lc + size > m + 32 + h->sizeofcmds) die("%s: битые load commands", path);
		if (cmd == LC_SEGMENT_64) {
			if (!strncmp((char *)lc + 8, "__TEXT", 16)) h->text = lc;
			if (!strncmp((char *)lc + 8, "__LINKEDIT", 16)) h->linkedit = lc;
			uint32_t nsects = rd32(lc + 64);
			for (uint32_t s = 0; s < nsects; s++) {
				uint32_t off = rd32(lc + 72 + s * 80 + 48);
				if (off && off < h->min_sect) h->min_sect = off;
			}
		} else if (cmd == LC_CODE_SIGNATURE) h->cs = lc;
		lc += size;
	}
	if (!h->text || !h->linkedit) die("%s: нет __TEXT или __LINKEDIT", path);
}

/* блоб из существующей подписи (тип 0 — CodeDirectory, 5 — XML-entitlements) */
static const uint8_t *find_blob(const uint8_t *m, size_t len, const macho_t *h, uint32_t type, uint32_t *blen) {
	if (!h->cs) return NULL;
	uint32_t off = rd32(h->cs + 8), size = rd32(h->cs + 12);
	if ((size_t)off + size > len || size < 12) return NULL;
	const uint8_t *sb = m + off;
	if (be32(sb) != 0xfade0cc0) return NULL;
	uint32_t count = be32(sb + 8);
	for (uint32_t i = 0; i < count && 12 + 8 * (i + 1) <= size; i++) {
		uint32_t t = be32(sb + 12 + 8 * i), o = be32(sb + 16 + 8 * i);
		if (t != type || (size_t)o + 8 > size) continue;
		uint32_t n = be32(sb + o + 4);
		if ((size_t)o + n > size || n < 8) return NULL;
		*blen = n;
		return sb + o;
	}
	return NULL;
}

/* ------------------------------------------------------------------ подпись одного Mach-O */
typedef struct { const char *ident; const uint8_t *ent; size_t ent_len; int keep_ent; } opts_t;

static uint8_t *sign_macho(uint8_t *m, size_t len, const char *path, const opts_t *op, size_t *outlen) {
	macho_t h;
	parse_macho(m, len, path, &h);
	uint8_t *linkedit = h.linkedit, *cs = h.cs;

	/* -M: сохранить entitlements из старой подписи */
	const uint8_t *ent_xml = op->ent; size_t ent_len = op->ent_len;
	uint8_t *kept = NULL;
	if (op->keep_ent && !ent_xml) {
		uint32_t bl;
		const uint8_t *b = find_blob(m, len, &h, 5, &bl);
		if (b && bl > 8) { kept = malloc(bl - 8 + 1); memcpy(kept, b + 8, bl - 8); kept[bl - 8] = 0; ent_xml = kept; ent_len = bl - 8; }
	}
	int has_ent = ent_xml != NULL;

	uint64_t le_off = rd64(linkedit + 40), le_size = rd64(linkedit + 48);
	size_t limit;
	if (cs) limit = rd32(cs + 8);
	else {
		/* подписи ещё нет: добавляем LC_CODE_SIGNATURE в запас после load commands */
		if (32 + h.sizeofcmds + 16 > h.min_sect) die("%s: нет места под LC_CODE_SIGNATURE (слинкуй с -Wl,-adhoc_codesign)", path);
		limit = align(le_off + le_size, 16);
		if (limit > len) {
			m = realloc(m, limit);
			memset(m + len, 0, limit - len);
			len = limit;
			parse_macho(m, len, path, &h);
			linkedit = h.linkedit;
		}
		cs = m + 32 + h.sizeofcmds;
		memset(cs, 0, 16);
		wr32(cs, LC_CODE_SIGNATURE);
		wr32(cs + 4, 16);
		wr32(m + 16, h.ncmds + 1);
		wr32(m + 20, h.sizeofcmds + 16);
	}
	if (limit < le_off || limit > len) die("%s: подпись не в __LINKEDIT", path);

	/* --- entitlements */
	buf_t der = { 0 };
	uint64_t exec_flags = h.filetype == MH_EXECUTE ? 0x1 : 0; /* CS_EXECSEG_MAIN_BINARY */
	if (has_ent) {
		node_t *root = parse_plist((const char *)ent_xml, ent_len);
		buf_t inner = { 0 };
		uint8_t ver[3] = { 0x02, 0x01, 0x01 }; /* INTEGER 1 */
		b_put(&inner, ver, 3);
		der_value(&inner, root);
		der_tlv(&der, 0x70, inner.p, inner.n); /* [APPLICATION 16] */
		if (h.filetype == MH_EXECUTE) {
			if (entitled(root, "get-task-allow") || entitled(root, "run-unsigned-code")) exec_flags |= 0x10;
			if (entitled(root, "com.apple.private.cs.debugger")) exec_flags |= 0x20;
			if (entitled(root, "dynamic-codesigning")) exec_flags |= 0x40;
			if (entitled(root, "com.apple.private.skip-library-validation")) exec_flags |= 0x80;
			if (entitled(root, "com.apple.private.amfi.can-load-cdhash")) exec_flags |= 0x100;
			if (entitled(root, "com.apple.private.amfi.can-execute-cdhash")) exec_flags |= 0x200;
		}
	}

	const char *ident = op->ident;
	if (!ident) {
		const char *s = path;
		for (const char *p = path; *p; p++) if (*p == '/' || *p == '\\') s = p + 1;
		ident = s;
	}

	/* --- размеры */
	const uint32_t PAGE = 4096;
	uint32_t nspecial = has_ent ? 7 : 2;
	uint32_t ncode = (uint32_t)((limit + PAGE - 1) / PAGE);
	size_t ident_len = strlen(ident) + 1;
	size_t cd_hdr = 88;
	size_t cd_len = cd_hdr + ident_len + (size_t)(nspecial + ncode) * 32;
	size_t req_len = 12;
	size_t entb_len = has_ent ? 8 + ent_len : 0;
	size_t derb_len = has_ent ? 8 + der.n : 0;
	uint32_t count = has_ent ? 4 : 2;
	size_t sb_len = 12 + 8 * count + cd_len + req_len + entb_len + derb_len;
	size_t datasize = align(sb_len, 16);

	/* --- новый файл: код до limit + подпись; правим LC_CODE_SIGNATURE и __LINKEDIT */
	size_t total = limit + datasize;
	uint8_t *o = calloc(1, total);
	memcpy(o, m, limit);
	uint8_t *ocs = o + (cs - m), *ole = o + (linkedit - m);
	wr32(ocs + 8, (uint32_t)limit);
	wr32(ocs + 12, (uint32_t)datasize);
	uint64_t new_le = total - le_off;
	wr64(ole + 48, new_le);
	if (rd64(ole + 32) < new_le) wr64(ole + 32, align(new_le, 0x4000));

	/* --- блобы */
	buf_t req = { 0 }, entb = { 0 }, derb = { 0 }, cd = { 0 };
	b_be32(&req, 0xfade0c01); b_be32(&req, 12); b_be32(&req, 0);
	if (has_ent) {
		b_be32(&entb, 0xfade7171); b_be32(&entb, (uint32_t)entb_len); b_put(&entb, ent_xml, ent_len);
		b_be32(&derb, 0xfade7172); b_be32(&derb, (uint32_t)derb_len); b_put(&derb, der.p, der.n);
	}

	uint64_t text_off = rd64(h.text + 40), text_size = rd64(h.text + 48);
	uint32_t hash_off = (uint32_t)(cd_hdr + ident_len + nspecial * 32);
	b_be32(&cd, 0xfade0c02);
	b_be32(&cd, (uint32_t)cd_len);
	b_be32(&cd, 0x20400);          /* version */
	b_be32(&cd, 0x2);              /* flags: adhoc */
	b_be32(&cd, hash_off);
	b_be32(&cd, (uint32_t)cd_hdr); /* identOffset */
	b_be32(&cd, nspecial);
	b_be32(&cd, ncode);
	b_be32(&cd, (uint32_t)limit);
	b_byte(&cd, 32);               /* hashSize */
	b_byte(&cd, 2);                /* hashType: SHA-256 */
	b_byte(&cd, 0);                /* platform */
	b_byte(&cd, 12);               /* pageSize: 2^12 */
	b_be32(&cd, 0);                /* spare2 */
	b_be32(&cd, 0);                /* scatterOffset */
	b_be32(&cd, 0);                /* teamOffset */
	b_be32(&cd, 0);                /* spare3 */
	b_be64(&cd, 0);                /* codeLimit64 */
	b_be64(&cd, text_off);         /* execSegBase */
	b_be64(&cd, text_size);        /* execSegLimit */
	b_be64(&cd, exec_flags);
	b_put(&cd, ident, ident_len);
	/* special slots: -7 … -1 (хранятся в обратном порядке перед hashOffset) */
	uint8_t zero[32] = { 0 }, hreq[32], hent[32], hder[32];
	sha256(req.p, req.n, hreq);
	if (has_ent) { sha256(entb.p, entb.n, hent); sha256(derb.p, derb.n, hder); }
	for (int slot = (int)nspecial; slot >= 1; slot--) {
		const uint8_t *hh = zero;
		if (slot == 2) hh = hreq;
		else if (slot == 5 && has_ent) hh = hent;
		else if (slot == 7 && has_ent) hh = hder;
		b_put(&cd, hh, 32);
	}
	for (uint32_t p = 0; p < ncode; p++) {
		size_t off = (size_t)p * PAGE, n = limit - off < PAGE ? limit - off : PAGE;
		uint8_t hh[32];
		sha256(o + off, n, hh);
		b_put(&cd, hh, 32);
	}
	if (cd.n != cd_len) die("внутренняя ошибка: размер CodeDirectory%s", NULL);

	/* --- SuperBlob */
	buf_t sb = { 0 };
	uint32_t off = 12 + 8 * count;
	b_be32(&sb, 0xfade0cc0); b_be32(&sb, (uint32_t)sb_len); b_be32(&sb, count);
	b_be32(&sb, 0); b_be32(&sb, off); off += (uint32_t)cd.n;
	b_be32(&sb, 2); b_be32(&sb, off); off += (uint32_t)req.n;
	if (has_ent) {
		b_be32(&sb, 5); b_be32(&sb, off); off += (uint32_t)entb.n;
		b_be32(&sb, 7); b_be32(&sb, off); off += (uint32_t)derb.n;
	}
	b_put(&sb, cd.p, cd.n);
	b_put(&sb, req.p, req.n);
	if (has_ent) { b_put(&sb, entb.p, entb.n); b_put(&sb, derb.p, derb.n); }
	if (sb.n != sb_len) die("внутренняя ошибка: размер SuperBlob%s", NULL);
	memcpy(o + limit, sb.p, sb.n);

	free(req.p); free(entb.p); free(derb.p); free(cd.p); free(sb.p); free(der.p); free(kept);
	*outlen = total;
	return o;
}

/* ------------------------------------------------------------------ сведения (-h) и entitlements (-e) */
static const char *arch_name(uint32_t cpu, uint32_t sub) {
	switch (cpu) {
	case 0x0100000c: return (sub & 0xff) == 2 ? "arm64e" : "arm64";
	case 0x0200000c: return "arm64_32";
	case 12: return "armv7";
	case 0x01000007: return "x86_64";
	case 7: return "i386";
	}
	return "?";
}

static void show_slice(uint8_t *m, size_t len, const char *path, int mode) {
	if (rd32(m) != MH_MAGIC_64) { if (mode == 'h') printf("arch: %s (32-бит, не разбирается)\n", arch_name(rd32(m + 4), rd32(m + 8))); return; }
	macho_t h;
	parse_macho(m, len, path, &h);
	uint32_t bl;
	const uint8_t *ent = find_blob(m, len, &h, 5, &bl);
	if (mode == 'e') { if (ent) fwrite(ent + 8, 1, bl - 8, stdout); return; }
	const char *ft = h.filetype == 2 ? "executable" : h.filetype == 6 ? "dylib" : h.filetype == 8 ? "bundle" : "other";
	printf("arch: %s\ntype: %s\n", arch_name(rd32(m + 4), rd32(m + 8)), ft);
	const uint8_t *cd = find_blob(m, len, &h, 0, &bl);
	if (!cd || bl < 88) { printf("signature: none\n"); return; }
	uint32_t flags = be32(cd + 12), identoff = be32(cd + 20), ncode = be32(cd + 28);
	printf("signature: %s\n", flags & 2 ? "ad-hoc" : "certificate");
	if (identoff < bl) printf("identifier: %.*s\n", (int)(bl - identoff), (const char *)cd + identoff);
	printf("pages: %u\n", ncode);
	if (be32(cd + 8) >= 0x20400 && bl >= 88) printf("execflags: 0x%llx\n", (unsigned long long)((uint64_t)be32(cd + 80) << 32 | be32(cd + 84)));
	printf("entitlements: %s\n", ent ? "yes" : "no");
	/* LC_ENCRYPTION_INFO_64 (0x2c): cryptid != 0 — бинарь из App Store, зашифрован FairPlay */
	uint32_t ncmds = rd32(m + 16), p = 32, enc = 0;
	for (uint32_t i = 0; i < ncmds && p + 8 <= len; i++) {
		uint32_t cmd = rd32(m + p), cs = rd32(m + p + 4);
		if (cs < 8) break;
		if (cmd == 0x2c && p + 20 <= len && rd32(m + p + 16)) enc = 1;
		p += cs;
	}
	printf("encrypted: %s\n", enc ? "yes" : "no");
}

/* ------------------------------------------------------------------ main */
#define FAT_MAGIC 0xcafebabeu

#ifdef _WIN32
static UINT old_cp;
static void restore_cp(void) { fflush(stdout); fflush(stderr); SetConsoleOutputCP(old_cp); }
#endif

int main(int argc, char **argv) {
#ifdef _WIN32
	argv = utf8_argv(&argc);
	old_cp = GetConsoleOutputCP();
	if (old_cp && old_cp != CP_UTF8) { SetConsoleOutputCP(CP_UTF8); atexit(restore_cp); }
#endif
	const char *ent_path = NULL, *path = NULL, *out_path = NULL;
	opts_t op = { 0 };
	int mode = 's';
	for (int i = 1; i < argc; i++) {
		if (!strncmp(argv[i], "-S", 2)) ent_path = argv[i][2] ? argv[i] + 2 : NULL;
		else if (!strncmp(argv[i], "-I", 2)) op.ident = argv[i] + 2;
		else if (!strcmp(argv[i], "-M")) op.keep_ent = 1;
		else if (!strcmp(argv[i], "-e")) mode = 'e';
		else if (!strcmp(argv[i], "-h")) mode = 'h';
		else if (!strcmp(argv[i], "-o") && i + 1 < argc) out_path = argv[++i];
		else if (argv[i][0] == '-' && argv[i][1]) die("неизвестный флаг %s", argv[i]);
		else path = argv[i];
	}
	if (!path) {
		fprintf(stderr,
			"usage: ipasign [-S[ent.plist]] [-M] [-I<id>] [-o out] <mach-o>   подписать (ad-hoc)\n"
			"       ipasign -e <mach-o>                                     вывести entitlements\n"
			"       ipasign -h <mach-o>                                     сведения о подписи\n"
			"  -M  оставить entitlements из старой подписи (если -S без файла)\n");
		return 2;
	}

	size_t len;
	uint8_t *m = read_file(path, &len);
	if (len < 8) die("%s: слишком маленький файл", path);
	int fat = be32(m) == FAT_MAGIC && be32(m + 4) < 32;

	if (mode != 's') {
		if (!fat) { show_slice(m, len, path, mode); return 0; }
		uint32_t n = be32(m + 4);
		for (uint32_t i = 0; i < n; i++) {
			const uint8_t *a = m + 8 + 20 * i;
			uint32_t off = be32(a + 8), sz = be32(a + 12);
			if ((size_t)off + sz > len) die("%s: битый fat-заголовок", path);
			show_slice(m + off, sz, path, mode);
			if (mode == 'e') break;
			if (i + 1 < n) printf("\n");
		}
		return 0;
	}

	if (ent_path) { op.ent = read_file(ent_path, &op.ent_len); }
	else op.ent = NULL;

	uint8_t *o; size_t total;
	if (!fat) {
		o = sign_macho(m, len, path, &op, &total);
	} else {
		/* fat: подписываем каждый 64-битный срез, 32-битные оставляем как есть */
		uint32_t n = be32(m + 4);
		uint8_t **sl = calloc(n, sizeof *sl); size_t *sz = calloc(n, sizeof *sz);
		uint32_t *al = calloc(n, sizeof *al);
		for (uint32_t i = 0; i < n; i++) {
			const uint8_t *a = m + 8 + 20 * i;
			uint32_t off = be32(a + 8), s = be32(a + 12);
			al[i] = be32(a + 16);
			if ((size_t)off + s > len || al[i] > 20) die("%s: битый fat-заголовок", path);
			uint8_t *c = malloc(s); memcpy(c, m + off, s);
			if (rd32(c) == MH_MAGIC_64) { sl[i] = sign_macho(c, s, path, &op, &sz[i]); free(c); }
			else { fprintf(stderr, "ipasign: %s: срез %s не 64-битный, оставлен без подписи\n", path, arch_name(be32(a), be32(a + 4))); sl[i] = c; sz[i] = s; }
		}
		size_t pos = 8 + 20 * (size_t)n;
		size_t *offs = calloc(n, sizeof *offs);
		for (uint32_t i = 0; i < n; i++) { offs[i] = align(pos, (size_t)1 << al[i]); pos = offs[i] + sz[i]; }
		total = pos;
		o = calloc(1, total);
		memcpy(o, m, 8 + 20 * (size_t)n);
		for (uint32_t i = 0; i < n; i++) {
			uint8_t *a = o + 8 + 20 * i;
			put_be32(a + 8, (uint32_t)offs[i]);
			put_be32(a + 12, (uint32_t)sz[i]);
			memcpy(o + offs[i], sl[i], sz[i]);
		}
	}

	const char *dst = out_path ? out_path : path;
	FILE *f = xfopen(dst, "wb");
	if (!f || fwrite(o, 1, total, f) != total || fclose(f)) die("не записать %s", dst);
	return 0;
}
