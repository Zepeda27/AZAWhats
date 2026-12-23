#import <UIKit/UIKit.h>

// Palabras clave: avisa cuando alguien las dice en un grupo silenciado (keywords, lista en aza_keywords)
@interface AZAWordsController : UITableViewController
@end
#ifdef __cplusplus
extern "C" {
#endif
NSArray<NSString *> *AZAWordList(void);
NSString *AZAWordIn(NSString *text, NSArray<NSString *> *words);      // la primera que aparece en el texto, o nil
#ifdef __cplusplus
}
#endif
