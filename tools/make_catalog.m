// Packs Memo's light and dark icons into Assets.car, so macOS shows the dark one when icons are set to Dark.
// Usage: make_catalog Assets.car light.png dark.png (build.sh runs it when Resources/Assets.car is missing)
//
// Normally Xcode's actool does this. Memo is built without Xcode, so this uses the code macOS itself has for the format.
// That code isn't public and could change; only this tool uses it, never the app, and its result is kept in Resources.
#import <AppKit/AppKit.h>
#import <dlfcn.h>

typedef struct { CGSize start, end, size; } Metrics;
@interface NSObject (CoreUI)
- (id)initWithPath:(NSString *)path;
- (void)setKeyFormatData:(NSData *)format;
- (void)setStorageVersion:(unsigned)version;
- (void)setSchemaVersion:(unsigned)version;
- (void)setDistilledInCoreUIVersion:(unsigned)version;
- (void)setDeploymentPlatform:(NSString *)platform;
- (void)setDeploymentPlatformVersion:(NSString *)version;
- (void)setColorSpaceID:(unsigned)space;
- (void)setKeySemantics:(int)semantics;
- (void)setVersionString:(const char *)version;
- (void)setAuthoringTool:(NSString *)tool;
- (void)setRenditionCount:(unsigned)count;
- (void)setAppearanceIdentifier:(unsigned short)number forName:(NSString *)name;
- (void)setRenditionKey:(const void *)key hotSpot:(CGPoint)point forName:(const char *)name;
- (BOOL)setAsset:(NSData *)asset forKey:(NSData *)key;
- (BOOL)writeToDiskAndCompact:(BOOL)compact;
- (id)initWithPixelWidth:(unsigned)width pixelHeight:(unsigned)height;
- (CGContextRef)bitmapContext;
- (id)initWithCanvasSize:(CGSize)size sliceCount:(unsigned)count layout:(short)layout;
- (void)setScaleFactor:(unsigned)scale;
- (void)addSliceRect:(CGRect)rect;
- (void)addMetrics:(Metrics)metrics;
- (void)addBitmap:(id)bitmap;
- (NSData *)CSIRepresentationWithCompression:(BOOL)compressed;
@end

// What identifies an entry, in the order Xcode writes it. Only the named ones are used here.
enum { kAppearance = 7, kElement = 1, kPart = 2, kSize = 9, kScale = 12, kName = 17 };
static const uint32_t order[] = {kAppearance, kElement, kPart, 4, kName, 8, kSize, 10, 14, kScale, 24, 19, 18, 25, 26, 27};
enum { kCount = sizeof order / sizeof *order, kIcons = 85, kPicture = 220, kSizeList = 218, kAppIcon = 6849 };

static NSData *key(int part, int scale, int appearance, int size) {
    uint16_t values[kCount] = {0};
    for (int i = 0; i < kCount; i++) switch (order[i]) {
        case kAppearance: values[i] = appearance; break;
        case kElement: values[i] = kIcons; break;
        case kPart: values[i] = part; break;
        case kSize: values[i] = size; break;
        case kScale: values[i] = scale; break;
        case kName: values[i] = kAppIcon; break;
    }
    return [NSData dataWithBytes:values length:sizeof values];
}

static NSData *picture(CGImageRef image, int points, int scale) {
    int pixels = points * scale;
    CGRect all = CGRectMake(0, 0, pixels, pixels);
    id bitmap = [[NSClassFromString(@"CSIBitmapWrapper") alloc] initWithPixelWidth:pixels pixelHeight:pixels];
    [bitmap setValue:@((unsigned)'ARGB') forKey:@"pixelFormat"];
    [bitmap setValue:@1 forKey:@"colorSpaceID"]; // sRGB
    CGContextRef context = [bitmap bitmapContext];
    CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
    CGContextClearRect(context, all);
    CGContextDrawImage(context, all, image);
    id entry = [[NSClassFromString(@"CSIGenerator") alloc] initWithCanvasSize:all.size sliceCount:1 layout:12];
    [entry setValue:[NSString stringWithFormat:@"AppIcon%dx%d.png", points, points] forKey:@"name"];
    [entry setValue:@((unsigned)'ARGB') forKey:@"pixelFormat"];
    [entry setValue:@1 forKey:@"colorSpaceID"];
    [entry setScaleFactor:scale];
    [entry addSliceRect:all];
    [entry addMetrics:(Metrics){CGSizeZero, CGSizeZero, all.size}];
    [entry addBitmap:bitmap];
    return [entry CSIRepresentationWithCompression:YES];
}

/// The entry that says which sizes there are.
static NSData *sizeList(const int *sizes, int count) {
    uint32_t properties[] = {1004, 8, 0, 0, 1006, 4, 1}, list[] = {'MSIS', 1, count};
    NSMutableData *data = [NSMutableData dataWithLength:184];
    uint8_t *header = data.mutableBytes;
    memcpy(header, "ISTC", 4);
    *(uint32_t *)(header + 4) = 1;
    *(uint16_t *)(header + 36) = 1010;
    strlcpy((char *)header + 40, "AppIcon", 128);
    memcpy(header + 168, (uint32_t[]){sizeof properties, 1, 0, sizeof list + 12 * count}, 16);
    [data appendBytes:properties length:sizeof properties];
    [data appendBytes:list length:sizeof list];
    for (int i = 0; i < count; i++) [data appendBytes:(uint32_t[]){sizes[i], sizes[i], i + 1} length:12];
    return data;
}

int main(int count, char **arguments) {
    @autoreleasepool {
        if (count != 4) { fprintf(stderr, "Usage: make_catalog Assets.car light.png dark.png\n"); return 2; }
        NSString *path = @(arguments[1]);
        dlopen("/System/Library/PrivateFrameworks/CoreUI.framework/CoreUI", RTLD_NOW);
        [NSFileManager.defaultManager removeItemAtPath:path error:nil];
        id catalog = [[NSClassFromString(@"CUIMutableCommonAssetStorage") alloc] initWithPath:path];
        if (!catalog) { fprintf(stderr, "This macOS can't write asset catalogs.\n"); return 1; }

        NSMutableData *format = [NSMutableData dataWithBytes:(uint32_t[]){'kfmt', 0, kCount} length:12];
        [format appendBytes:order length:sizeof order];
        [catalog setKeyFormatData:format];
        [catalog setStorageVersion:17];
        [catalog setSchemaVersion:2];
        [catalog setDistilledInCoreUIVersion:1011];
        [catalog setDeploymentPlatform:@"macosx"];
        [catalog setDeploymentPlatformVersion:@"14.0"];
        [catalog setColorSpaceID:1];
        [catalog setKeySemantics:2];
        [catalog setVersionString:"Memo"];
        [catalog setAuthoringTool:@"make_catalog"];
        [catalog setAppearanceIdentifier:0 forName:@"NSAppearanceNameSystem"];
        [catalog setAppearanceIdentifier:1 forName:@"NSAppearanceNameDarkAqua"];

        const int sizes[] = {16, 32, 128, 256, 512}, sizeCount = 5;
        int entries = 1;
        [catalog setAsset:sizeList(sizes, sizeCount) forKey:key(kSizeList, 1, 0, 0)];
        for (int dark = 0; dark < 2; dark++) {
            CGImageRef image = [(NSBitmapImageRep *)[NSBitmapImageRep imageRepWithContentsOfFile:@(arguments[2 + dark])] CGImage];
            if (!image) { fprintf(stderr, "Can't read %s\n", arguments[2 + dark]); return 1; }
            for (int i = 0; i < sizeCount; i++) for (int scale = 1; scale <= 2; scale++) {
                NSData *entry = picture(image, sizes[i], scale);
                if (!entry || ![catalog setAsset:entry forKey:key(kPicture, scale, dark, i + 1)]) { fprintf(stderr, "Can't add the icon.\n"); return 1; }
                entries++;
            }
        }
        uint16_t icon[] = {kElement, kIcons, kPart, kPicture, kName, kAppIcon, 0, 0};
        [catalog setRenditionKey:icon hotSpot:CGPointZero forName:"AppIcon"];
        [catalog setRenditionCount:entries];
        return [catalog writeToDiskAndCompact:YES] ? 0 : 1;
    }
}
