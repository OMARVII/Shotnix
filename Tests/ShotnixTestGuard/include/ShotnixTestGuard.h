#import <Foundation/Foundation.h>

/// Whether tests may take the main display and the keyboard
/// (SHOTNIX_FOREGROUND_TESTS=1). Off, the guard keeps them out of the way.
FOUNDATION_EXPORT BOOL ShotnixTestsMayTakeTheForeground(void);
