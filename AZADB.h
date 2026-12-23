#import <Foundation/Foundation.h>
#import <sqlite3.h>

// Leer ChatStorage.sqlite sin tocarla (solo lectura, fuera del hilo principal)
#ifdef __cplusplus
extern "C" {
#endif
sqlite3 *AZADBOpen(void);                                                  // cerrar con sqlite3_close; NULL si no se pudo
void AZARows(sqlite3 *db, NSString *sql, void (^row)(sqlite3_stmt *s));
BOOL AZAColumns(sqlite3 *db, NSString *table, NSArray<NSString *> *want);  // ¿siguen existiendo esas columnas?
NSString *AZAText8(sqlite3_stmt *s, int column);                           // nil si está vacía
#ifdef __cplusplus
}
#endif
