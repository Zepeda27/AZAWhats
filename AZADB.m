#import "AZADB.h"
#import "AZABackup.h"
#import "AZALog.h"

sqlite3 *AZADBOpen(void) {
    NSString *path = nil;
    for (NSURL *u in [AZABackup databases]) if ([u.lastPathComponent isEqual:@"ChatStorage.sqlite"]) path = u.path;
    sqlite3 *db = NULL;
    if (!path || sqlite3_open_v2(path.fileSystemRepresentation, &db, SQLITE_OPEN_READONLY, NULL) != SQLITE_OK) {
        AZALog(@"🗄️ no se pudo leer la base de chats");
        sqlite3_close(db);
        return NULL;
    }
    sqlite3_busy_timeout(db, 3000);
    return db;
}
void AZARows(sqlite3 *db, NSString *sql, void (^row)(sqlite3_stmt *)) {
    sqlite3_stmt *s = NULL;
    if (sqlite3_prepare_v2(db, sql.UTF8String, -1, &s, NULL) != SQLITE_OK) { AZALog(@"🗄️ consulta: %s", sqlite3_errmsg(db)); return; }
    while (sqlite3_step(s) == SQLITE_ROW) row(s);
    sqlite3_finalize(s);
}
NSString *AZAText8(sqlite3_stmt *s, int column) {
    const char *t = (const char *)sqlite3_column_text(s, column);
    return t && *t ? @(t) : nil;
}
BOOL AZAColumns(sqlite3 *db, NSString *table, NSArray<NSString *> *want) {
    NSMutableSet *have = [NSMutableSet set];
    AZARows(db, [NSString stringWithFormat:@"PRAGMA table_info(%@)", table], ^(sqlite3_stmt *s) { NSString *n = AZAText8(s, 1); if (n) [have addObject:n]; });
    for (NSString *w in want) if (![have containsObject:w]) { AZALog(@"🗄️ falta %@.%@", table, w); return NO; }
    return YES;
}
