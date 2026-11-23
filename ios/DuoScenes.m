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

// « Écran principal » vu par le moteur. Sur l'iPhone Duo, UIScreen.mainScreen reste l'écran
// EXTÉRIEUR (678x466) même déplié, et UIScreen.screens en compte deux : un moteur ancien y lit
// sa résolution et y place sa fenêtre (SDL 2 prend l'autre écran pour un écran externe).
// On lui présente donc un seul écran : celui où se trouve la scène de l'app.
@interface UIScreen (DuoScenes)
@end
@implementation UIScreen (DuoScenes)
+ (UIScreen *)duoScenes_mainScreen {
    UIScreen *s = gScene.screen;
    return s ?: [self duoScenes_mainScreen];   // implémentation d'origine (échangée)
}
+ (NSArray<UIScreen *> *)duoScenes_screens {
    UIScreen *s = gScene.screen;
    return s ? @[s] : [self duoScenes_screens];
}
@end

// Sur le Duo, l'écran intérieur « se déconnecte » au pliage et « se reconnecte » au dépliage.
// Un moteur qui suit ces annonces (SDL 2 : UIKit_DelDisplay) détruit alors l'écran où se trouve
// sa propre fenêtre et plante. Comme on lui présente un écran unique, on ne lui transmet pas
// ces annonces : ses demandes d'abonnement sont ignorées (celles du système passent).
static BOOL CodeDeLApp(id observateur) {
    const char *image = class_getImageName([observateur class]);
    if (!image) return YES;
    return strstr(image, "/System/Library/") == NULL && strstr(image, "/usr/lib/") == NULL;
}
@interface NSNotificationCenter (DuoScenes)
@end
@implementation NSNotificationCenter (DuoScenes)
- (void)duoScenes_addObserver:(id)observer selector:(SEL)sel name:(NSNotificationName)name object:(id)obj {
    if (name && ([name isEqualToString:UIScreenDidConnectNotification] ||
                 [name isEqualToString:UIScreenDidDisconnectNotification]) && CodeDeLApp(observer)) {
        return;
    }
    [self duoScenes_addObserver:observer selector:sel name:name object:obj];   // implémentation d'origine
}
@end

static void EchangeClasse(Class c, SEL a, SEL b) {
    Method ma = class_getClassMethod(c, a), mb = class_getClassMethod(c, b);
    if (ma && mb) method_exchangeImplementations(ma, mb);
}

static void Echange(Class c, SEL a, SEL b) {
    Method ma = class_getInstanceMethod(c, a), mb = class_getInstanceMethod(c, b);
    if (ma && mb) method_exchangeImplementations(ma, mb);
}

// Démarrage du moteur retardé jusqu'à la scène. SDL (2 et 3 avant 3.4) lance le jeu depuis
// -[délégué postFinishLaunch], juste après le lancement de l'app : avec les scènes, c'est AVANT
// que la scène soit connectée. Le jeu lirait alors la taille de l'écran extérieur du Duo et
// créerait sa fenêtre dessus (image décalée ou écran noir). On retient donc cet appel et on le
// rejoue dès que la scène est là (ou au bout de 3 s, par sécurité).
static IMP gDemarrageOrigine = NULL;
static id gDelegueEnAttente = nil;
static SEL gSelDemarrage = NULL;

static void LanceMoteur(void) {
    id d = gDelegueEnAttente;
    if (!d || !gDemarrageOrigine) return;
    gDelegueEnAttente = nil;
    NSLog(@"[DuoScenes] démarrage du moteur (scène %@)", gScene ? @"connectée" : @"absente");
    ((void (*)(id, SEL))gDemarrageOrigine)(d, gSelDemarrage);
}

static void DemarrageRetenu(id self, SEL _cmd) {
    if (gScene) { ((void (*)(id, SEL))gDemarrageOrigine)(self, _cmd); return; }
    gDelegueEnAttente = self;
    // Par un minuteur de la boucle d'événements, JAMAIS par dispatch_async : le moteur ne rend
    // pas la main, et lancé depuis un bloc de la file principale il la bloquerait pour toujours.
    [NSTimer scheduledTimerWithTimeInterval:3 repeats:NO block:^(NSTimer *t) { LanceMoteur(); }];
}

static void RetientDemarrage(void) {
    id d = UIApplication.sharedApplication.delegate;
    gSelDemarrage = NSSelectorFromString(@"postFinishLaunch");
    Method m = d ? class_getInstanceMethod([d class], gSelDemarrage) : NULL;
    if (!m || gDemarrageOrigine) return;
    gDemarrageOrigine = method_setImplementation(m, (IMP)DemarrageRetenu);
}

__attribute__((constructor)) static void DuoScenesInstalle(void) {
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                    object:nil queue:nil usingBlock:^(NSNotification *n) {
        RetientDemarrage();
    }];
    Echange(UIWindow.class, @selector(initWithFrame:), @selector(duoScenes_initWithFrame:));
    Echange(UIWindow.class, @selector(makeKeyAndVisible), @selector(duoScenes_makeKeyAndVisible));
    Echange(NSNotificationCenter.class, @selector(addObserver:selector:name:object:),
            @selector(duoScenes_addObserver:selector:name:object:));
    EchangeClasse(UIScreen.class, @selector(mainScreen), @selector(duoScenes_mainScreen));
    EchangeClasse(UIScreen.class, @selector(screens), @selector(duoScenes_screens));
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
    [NSTimer scheduledTimerWithTimeInterval:0 repeats:NO block:^(NSTimer *t) { LanceMoteur(); }];
    NSLog(@"[DuoScenes] scène connectée, %lu fenêtre(s) rattachée(s)", (unsigned long)gScene.windows.count);
    NSLog(@"[DuoScenes] écran principal %.0fx%.0f, écran de la scène %.0fx%.0f, même objet : %d, écrans : %lu",
          UIScreen.mainScreen.bounds.size.width, UIScreen.mainScreen.bounds.size.height,
          gScene.screen.bounds.size.width, gScene.screen.bounds.size.height,
          UIScreen.mainScreen == gScene.screen, (unsigned long)UIScreen.screens.count);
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
