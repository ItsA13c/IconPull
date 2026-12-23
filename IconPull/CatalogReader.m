#import "CatalogReader.h"
#import <dlfcn.h>
#import <objc/message.h>

// CoreUI is a private framework: iOS has no public API that lists what is inside an
// Assets.car. Everything is looked up at runtime and checked before it is called.
@interface NSObject (IconPullCoreUI)
- (nullable instancetype)initWithURL:(NSURL *)url error:(NSError **)error;
- (void)enumerateNamedLookupsUsingBlock:(void (^)(id lookup))block;
- (NSArray *)imagesWithName:(NSString *)name;
@end

@interface CatalogIcon ()
- (instancetype)initWithName:(NSString *)name appearance:(NSString *)appearance image:(CGImageRef)image;
@end

@implementation CatalogIcon
- (instancetype)initWithName:(NSString *)name appearance:(NSString *)appearance image:(CGImageRef)image {
    if ((self = [super init])) {
        _name = [name copy];
        _appearance = [appearance copy];
        _image = CGImageRetain(image);
    }
    return self;
}
- (void)dealloc {
    CGImageRelease(_image);
}
@end

static NSString *StringValue(id object, SEL selector) {
    if (![object respondsToSelector:selector]) return nil;
    id value = ((id(*)(id, SEL))objc_msgSend)(object, selector);
    return [value isKindOfClass:NSString.class] ? value : nil;
}

/// "UIAppearanceDark" -> "Dark"; the default look -> "".
static NSString *FriendlyAppearance(NSString *raw) {
    if (raw.length == 0 || [raw isEqualToString:@"UIAppearanceAny"]) return @"";
    if ([raw isEqualToString:@"ISAppearanceTintable"]) return @"Tinted";
    NSRange range = [raw rangeOfString:@"Appearance"];
    NSString *tail = range.location == NSNotFound ? raw : [raw substringFromIndex:NSMaxRange(range)];
    return tail.length ? tail : raw;
}

@implementation CatalogReader

+ (NSArray<CatalogIcon *> *)iconsInCatalogAtURL:(NSURL *)url names:(NSSet<NSString *> *)names {
    dlopen("/System/Library/PrivateFrameworks/CoreUI.framework/CoreUI", RTLD_LAZY);
    Class catalogClass = NSClassFromString(@"CUICatalog");
    if (![catalogClass instancesRespondToSelector:@selector(initWithURL:error:)] ||
        ![catalogClass instancesRespondToSelector:@selector(enumerateNamedLookupsUsingBlock:)] ||
        ![catalogClass instancesRespondToSelector:@selector(imagesWithName:)]) return @[];

    NSMutableDictionary<NSArray *, CatalogIcon *> *best = [NSMutableDictionary dictionary];
    @try {
        id catalog = [[catalogClass alloc] initWithURL:url error:nil];
        if (!catalog) return @[];

        // Only app icons are stored as multi-size sets, so this also finds icons
        // that Info.plist forgot to declare, without picking up ordinary images.
        NSMutableSet<NSString *> *iconNames = [names mutableCopy];
        Class multisize = NSClassFromString(@"CUINamedMultisizeImageSet");
        [catalog enumerateNamedLookupsUsingBlock:^(id lookup) {
            NSString *name = StringValue(lookup, @selector(name));
            if (name && multisize && [lookup isKindOfClass:multisize]) [iconNames addObject:name];
        }];

        Class imageClass = NSClassFromString(@"CUINamedImage");
        SEL imageSelector = NSSelectorFromString(@"image");
        // Enumerated images can report generated file names instead of the icon's name,
        // so the artwork itself is always fetched by icon name.
        for (NSString *name in iconNames) {
            for (id lookup in [catalog imagesWithName:name]) {
                @autoreleasepool {
                    if (![lookup isKindOfClass:imageClass] || ![lookup respondsToSelector:imageSelector]) continue;
                    CGImageRef image = ((CGImageRef(*)(id, SEL))objc_msgSend)(lookup, imageSelector);
                    if (!image) continue;

                    NSString *appearance =
                        FriendlyAppearance(StringValue(lookup, NSSelectorFromString(@"appearance")));
                    NSArray *key = @[name, appearance];
                    CGImageRef current = best[key].image;
                    size_t width = CGImageGetWidth(image), currentWidth = current ? CGImageGetWidth(current) : 0;
                    BOOL deeper = current && width == currentWidth &&
                        CGImageGetBitsPerComponent(image) > CGImageGetBitsPerComponent(current);
                    if (width > currentWidth || deeper) {
                        best[key] = [[CatalogIcon alloc] initWithName:name appearance:appearance image:image];
                    }
                }
            }
        }
    } @catch (NSException *exception) {
        NSLog(@"CoreUI failed: %@", exception);
    }
    return [best.allValues sortedArrayUsingComparator:^(CatalogIcon *a, CatalogIcon *b) {
        NSComparisonResult order = [a.name compare:b.name];
        return order ?: [a.appearance compare:b.appearance];
    }];
}

@end
