#import <Foundation/Foundation.h>
#import <TgVoipFramework/TgVoipWebrtc/OngoingCallThreadLocalContext.h>
#include <dlfcn.h>
#include <stdio.h>

typedef struct tdsqlite3 tdsqlite3;
extern int tdsqlite3_open(const char *, tdsqlite3 **);
extern int tdsqlite3_key(tdsqlite3 *, const void *, int);
extern int tdsqlite3_exec(tdsqlite3 *, const char *, int (*)(void *, int, char **, char **), void *, char **);
extern int tdsqlite3_close(tdsqlite3 *);
extern const char *tdsqlite3_errmsg(tdsqlite3 *);
extern void tdsqlite3_free(void *);
static int execSQL(tdsqlite3 *db, const char *sql) {
    char *error = NULL;
    int code = tdsqlite3_exec(db, sql, NULL, NULL, &error);
    if (code) fprintf(stderr, "SQLite code %d: %s\n", code, error ? error : tdsqlite3_errmsg(db));
    if (error) tdsqlite3_free(error);
    return code;
}
struct ExpectedValue { const char *text; int count; };
static int checkValue(void *context, int count, char **values, char **columns) {
    struct ExpectedValue *expected = context;
    expected->count++;
    return count != 1 || !values[0] || strcmp(values[0], expected->text) != 0;
}
static int expectSQL(tdsqlite3 *db, const char *sql, const char *expectedText) {
    struct ExpectedValue expected = { expectedText, 0 };
    int code = tdsqlite3_exec(db, sql, checkValue, &expected, NULL);
    if (code || expected.count != 1) {
        fprintf(stderr, "SQL value check failed (code=%d, rows=%d)\n", code, expected.count);
        return 1;
    }
    return 0;
}
int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 2) return 64;
        [[NSFileManager defaultManager] createDirectoryAtPath:@(argv[1]) withIntermediateDirectories:YES attributes:nil error:NULL];
        printf("VoIP versions: %lu\n", (unsigned long)[OngoingCallThreadLocalContextWebrtc versionsWithIncludeReference:NO].count);
        fflush(stdout);
        unsigned char key[32]; memset(key, 1, sizeof(key));
        for (int round = 0; round < 30; round++) {
            NSString *file = [@(argv[1]) stringByAppendingPathComponent:[NSString stringWithFormat:@"probe-%d.sqlite", round]];
            for (int reopen = 0; reopen < 2; reopen++) {
                tdsqlite3 *db = NULL;
                if (tdsqlite3_open(file.fileSystemRepresentation, &db) || tdsqlite3_key(db, key, sizeof(key))) return 1;
                if (execSQL(db, "PRAGMA journal_mode=WAL; CREATE TABLE IF NOT EXISTS dialogs(id INTEGER PRIMARY KEY, value BLOB); BEGIN;")) return 2;
                for (int item = 0; item < 200; item++) {
                    char sql[256];
                    snprintf(sql, sizeof(sql), "INSERT OR REPLACE INTO dialogs VALUES(%d,randomblob(%d));", item, 512 + item * 7);
                    if (execSQL(db, sql)) return 3;
                }
                if (execSQL(db, "COMMIT; BEGIN; UPDATE dialogs SET value=randomblob(3000); ROLLBACK;")) return 4;
                if (expectSQL(db, "PRAGMA integrity_check;", "ok") || expectSQL(db, "SELECT count(*) FROM dialogs;", "200")) return 6;
                if (tdsqlite3_close(db)) return 5;
                NSData *bytes = [NSData dataWithContentsOfFile:file];
                if (bytes.length < 16 || memcmp(bytes.bytes, "SQLite format 3", 15) == 0) return 7;
            }
            printf("Encrypted round %d passed\n", round + 1); fflush(stdout);
        }
        puts("Encrypted database + VoIP probe passed");
    }
    return 0;
}
