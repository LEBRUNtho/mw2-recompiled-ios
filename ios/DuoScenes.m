// DuoScenes.m : adaptateur « scènes UIKit » pour les moteurs qui ne les connaissent pas
// (winit, SDL 2, SDL 3.2…). iOS 27 refuse de lancer une app compilée avec son kit si elle
// n'utilise pas les scènes, et une app marquée « kit 26 » tourne en mode compatibilité
// (taille d'iPhone 8) sur l'iPhone Duo. Avec ce fichier, le moteur reste tel quel.
//
// Mode d'emploi :
//   1. Ajouter ce fichier à la cible (compiler avec -fobjc-arc), lier au VRAI kit iOS 27.
//   2. Dans Info.plist :
//        UIApplicationSceneManifest > UISceneConfigurations > UIWindowSceneSessionRoleApplication
//        = [ { UISceneConfigurationName = "Default"; UISceneDelegateClassName = "DuoScenes"; } ]
//      et UIApplicationSupportsMultipleScenes = NO.
//
// Ce qu'il fait :
//   - toute UIWindow créée « à l'ancienne » (initWithFrame:, sans scène) est rattachée à la
//     scène de l'app dès qu'elle existe ;
//   - les événements de la scène (active, inactive, arrière-plan, premier plan, ouverture
//     d'URL) sont retransmis au délégué d'application du moteur, qui ne les recevrait plus.

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static UIWindowScene *gScene = nil;
static NSHashTable<UIWindow *> *gEnAttente = nil;
static NSHashTable<UIWindow *> *gRattachees = nil;   // fenêtres du moteur qu'on a rattachées

static void Rattache(UIWindow *w) {
    if (!w || w.windowScene) return;
    if (gScene) {
        w.windowScene = gScene;
        CGRect b = gScene.coordinateSpace.bounds;   // (comparaison à la main : pas de dépendance à CoreGraphics)
        if (w.frame.size.width != b.size.width || w.frame.size.height != b.size.height) w.frame = b;
        if (!gRattachees) gRattachees = [NSHashTable weakObjectsHashTable];
        [gRattachees addObject:w];
    } else {
        if (!gEnAttente) gEnAttente = [NSHashTable weakObjectsHashTable];
        [gEnAttente addObject:w];
    }
}

@interface UIWindow (DuoScenes)
@end
@implementation UIWindow (DuoScenes)
- (instancetype)duoScenes_initWithFrame:(CGRect)frame {
    UIWindow *w = [self duoScenes_initWithFrame:frame];   // implémentation d'origine (échangée)
    Rattache(w);
    return w;
}
- (void)duoScenes_makeKeyAndVisible {
    Rattache(self);
    [self duoScenes_makeKeyAndVisible];
}
@end

static void Echange(Class c, SEL a, SEL b) {
    Method ma = class_getInstanceMethod(c, a), mb = class_getInstanceMethod(c, b);
    if (ma && mb) method_exchangeImplementations(ma, mb);
}

__attribute__((constructor)) static void DuoScenesInstalle(void) {
    Echange(UIWindow.class, @selector(initWithFrame:), @selector(duoScenes_initWithFrame:));
    Echange(UIWindow.class, @selector(makeKeyAndVisible), @selector(duoScenes_makeKeyAndVisible));
}

@interface DuoScenes : UIResponder <UIWindowSceneDelegate>
@end

@implementation DuoScenes

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session
      options:(UISceneConnectionOptions *)options {
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    gScene = (UIWindowScene *)scene;
    for (UIWindow *w in gEnAttente.allObjects) Rattache(w);
    [gEnAttente removeAllObjects];
    NSLog(@"[DuoScenes] scène connectée, %lu fenêtre(s) rattachée(s)", (unsigned long)gScene.windows.count);
}

// La scène change de taille (iPhone Duo plié/déplié, rotation) : certains moteurs (SDL 3.2)
// figent la taille de leur fenêtre, on la recale donc nous-mêmes sur celle de la scène.
- (void)recale:(UIWindowScene *)scene {
    CGRect b = scene.coordinateSpace.bounds;
    for (UIWindow *w in gRattachees.allObjects) {
        NSLog(@"[DuoScenes] scène %.0fx%.0f, fenêtre %.0fx%.0f (rattachée : %d), vue %.0fx%.0f, écran %.0fx%.0f",
              b.size.width, b.size.height, w.frame.size.width, w.frame.size.height, w.windowScene == scene,
              w.rootViewController.view.frame.size.width, w.rootViewController.view.frame.size.height,
              scene.screen.bounds.size.width, scene.screen.bounds.size.height);
        if (w.windowScene != scene) continue;
        if (w.frame.size.width != b.size.width || w.frame.size.height != b.size.height ||
            w.frame.origin.x != 0 || w.frame.origin.y != 0) {
            w.frame = b;
        }
        // La vue du moteur aussi : créée à une autre taille que sa fenêtre (portrait au départ),
        // elle garde sinon ce décalage à chaque redimensionnement automatique.
        UIView *v = w.rootViewController.view;
        if (v && (v.frame.size.width != b.size.width || v.frame.size.height != b.size.height ||
                  v.frame.origin.x != 0 || v.frame.origin.y != 0)) {
            v.frame = w.bounds;
            [v setNeedsLayout];
        }
    }
}
- (void)windowScene:(UIWindowScene *)windowScene
    didUpdateCoordinateSpace:(id<UICoordinateSpace>)previousCoordinateSpace
        interfaceOrientation:(UIInterfaceOrientation)previousInterfaceOrientation
             traitCollection:(UITraitCollection *)previousTraitCollection {
    [self recale:windowScene];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self recale:windowScene];
    });
}

- (void)relaie:(SEL)sel {
    UIApplication *app = UIApplication.sharedApplication;
    id<UIApplicationDelegate> d = app.delegate;
    if ([d respondsToSelector:sel]) {
        void (*f)(id, SEL, UIApplication *) = (void (*)(id, SEL, UIApplication *))[(NSObject *)d methodForSelector:sel];
        f(d, sel, app);
    }
}
- (void)sceneDidBecomeActive:(UIScene *)scene     { [self relaie:@selector(applicationDidBecomeActive:)]; }
- (void)sceneWillResignActive:(UIScene *)scene    { [self relaie:@selector(applicationWillResignActive:)]; }
- (void)sceneDidEnterBackground:(UIScene *)scene  { [self relaie:@selector(applicationDidEnterBackground:)]; }
- (void)sceneWillEnterForeground:(UIScene *)scene { [self relaie:@selector(applicationWillEnterForeground:)]; }

- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)contexts {
    UIApplication *app = UIApplication.sharedApplication;
    id<UIApplicationDelegate> d = app.delegate;
    if (![d respondsToSelector:@selector(application:openURL:options:)]) return;
    for (UIOpenURLContext *c in contexts) [d application:app openURL:c.URL options:@{}];
}

@end
