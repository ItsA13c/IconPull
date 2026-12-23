#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// One app icon rendition from a compiled asset catalog, at its largest pixel size.
@interface CatalogIcon : NSObject
@property (nonatomic, readonly, copy) NSString *name;
/// Empty for the default look, otherwise "Dark", "Tinted", ...
@property (nonatomic, readonly, copy) NSString *appearance;
@property (nonatomic, readonly) CGImageRef image;
@end

@interface CatalogReader : NSObject
/// Reads the largest rendition of every app icon in an Assets.car, per appearance.
/// `names` are the icon names declared in Info.plist. Returns an empty array if unreadable.
+ (NSArray<CatalogIcon *> *)iconsInCatalogAtURL:(NSURL *)url names:(NSSet<NSString *> *)names;
@end

NS_ASSUME_NONNULL_END
