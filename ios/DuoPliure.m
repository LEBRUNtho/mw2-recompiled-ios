// DuoPliure.m : écran « Déplie l'iPhone pour jouer » pour l'iPhone Duo (pliant).
//
// Un seul fichier à ajouter à la cible de l'app, rien à appeler : il s'installe tout seul.
// Tant que le Duo est plié (écran extérieur), il recouvre le jeu d'un écran noir avec le
// logo du jeu et un message, et bloque le tactile. Dès qu'on déplie, il disparaît.
//
// - Sans effet sur les autres iPhone et sur iOS < 27.1 (l'API de charnière est cherchée
//   à l'exécution, donc le fichier compile avec n'importe quel kit iOS).
// - Logo : image « DuoLogo » du paquet (ou celle nommée par la clé Info « DuoLogoName »),
//   sinon l'icône de l'app.
// - Pause : aucune par défaut (le jeu continue derrière l'écran) ; « inactivité simulée »
//   possible avec la clé Info DuoPauseInactivite = YES, à vérifier moteur par moteur.
// - Pause maison (facultatif) : DuoPliureSetCallback(ma_fonction) ; elle reçoit 1 quand
//   l'iPhone est plié, 0 quand il est déplié. La notification « DuoPliureChanged »
//   (userInfo « plie » = @YES/@NO) est aussi postée.
//
// Compiler avec -fobjc-arc.

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <sys/utsname.h>

static void (*gCallback)(int) = NULL;
static UIWindow *gOverlay = nil;
static BOOL gPlie = NO;
static NSInteger gStatutCharniere = -1;   // -1 inconnu, sinon UIHingeStatus (1 = fermée)
static char kCleInteraction;

// Liaison C, pour que le même fichier serve aussi renommé en .mm (Objective-C++).
#ifdef __cplusplus
extern "C" {
#endif
void DuoPliureSetCallback(void (*cb)(int));
int DuoPliureEstPlie(void);
#ifdef __cplusplus
}
#endif

void DuoPliureSetCallback(void (*cb)(int)) { gCallback = cb; if (cb && gPlie) cb(1); }
int DuoPliureEstPlie(void) { return gPlie ? 1 : 0; }

// Accès sans dépendance d'édition de liens, pour du code d'une AUTRE bibliothèque de l'app
// (moteur dans un framework) :  objc_msgSend(objc_getClass("DuoPliureEtat"), sel_registerName("estPlie"))
@interface DuoPliureEtat : NSObject
+ (BOOL)estPlie;
@end
@implementation DuoPliureEtat
+ (BOOL)estPlie { return gPlie; }
@end

static BOOL EstUnDuo(void) {
    static BOOL duo; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *m = NSProcessInfo.processInfo.environment[@"SIMULATOR_MODEL_IDENTIFIER"];
        if (!m) { struct utsname u; uname(&u); m = @(u.machine); }
        duo = [m isEqualToString:@"iPhone19,4"];
    });
    return duo;
}

static NSString *Texte(void) {
    NSString *l = NSLocale.preferredLanguages.firstObject ?: @"fr";
    return [l hasPrefix:@"fr"] ? @"Déplie l'iPhone pour jouer" : @"Unfold your iPhone to play";
}

static UIImage *Logo(void) {
    NSDictionary *info = NSBundle.mainBundle.infoDictionary;
    NSString *nomLogo = info[@"DuoLogoName"] ?: @"DuoLogo";   // clé facultative de la fiche Info
    UIImage *i = [UIImage imageNamed:nomLogo];
    if (i) return i;
    NSDictionary *prim = info[@"CFBundleIcons"][@"CFBundlePrimaryIcon"];
    NSMutableArray *noms = [NSMutableArray array];
    for (NSString *n in [prim[@"CFBundleIconFiles"] reverseObjectEnumerator]) [noms addObject:n];
    if (prim[@"CFBundleIconName"]) [noms addObject:prim[@"CFBundleIconName"]];
    for (NSString *n in [info[@"CFBundleIconFiles"] reverseObjectEnumerator]) [noms addObject:n];
    if (info[@"CFBundleIconFile"]) [noms addObject:info[@"CFBundleIconFile"]];
    for (NSString *n in noms) { i = [UIImage imageNamed:n]; if (i) return i; }
    return nil;
}

@interface DuoPliureVC : UIViewController
@end
@implementation DuoPliureVC
- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)prefersHomeIndicatorAutoHidden { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAll; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;

    UIImageView *logo = [[UIImageView alloc] initWithImage:Logo()];
    logo.contentMode = UIViewContentModeScaleAspectFit;
    logo.layer.cornerRadius = 28;
    logo.clipsToBounds = YES;

    UILabel *nom = [UILabel new];
    NSDictionary *info = NSBundle.mainBundle.infoDictionary;
    nom.text = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"];
    nom.font = [UIFont systemFontOfSize:22 weight:UIFontWeightSemibold];
    nom.textColor = UIColor.whiteColor; nom.textAlignment = NSTextAlignmentCenter;

    UILabel *msg = [UILabel new];
    msg.text = Texte();
    msg.font = [UIFont systemFontOfSize:17 weight:UIFontWeightRegular];
    msg.textColor = [UIColor colorWithWhite:1 alpha:0.7]; msg.textAlignment = NSTextAlignmentCenter;
    msg.numberOfLines = 0;

    UIStackView *pile = [[UIStackView alloc] initWithArrangedSubviews:@[logo, nom, msg]];
    pile.axis = UILayoutConstraintAxisVertical; pile.alignment = UIStackViewAlignmentCenter;
    pile.spacing = 14; [pile setCustomSpacing:22 afterView:logo];
    pile.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:pile];
    [NSLayoutConstraint activateConstraints:@[
        [logo.widthAnchor constraintEqualToConstant:128],
        [logo.heightAnchor constraintEqualToConstant:128],
        [pile.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [pile.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [pile.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:24],
        [pile.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-24],
    ]];
}
@end

static UIWindowScene *SceneActive(void) {
    UIWindowScene *repli = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        if (![s.session.role isEqualToString:UIWindowSceneSessionRoleApplication]) continue;
        if (s.activationState == UISceneActivationStateForegroundActive) return (UIWindowScene *)s;
        repli = (UIWindowScene *)s;
    }
    return repli;
}

// Plié = charnière fermée. Si la charnière ne dit rien, on se rabat sur la taille :
// sur un Duo, un petit côté de moins de 500 points = écran extérieur (466 contre 669).
static BOOL CalculePlie(void) {
    if (!EstUnDuo()) return NO;
    if (gStatutCharniere == 1) return YES;
    if (gStatutCharniere > 1) return NO;
    UIWindowScene *sc = SceneActive();
    if (!sc) return NO;
    CGSize t = sc.coordinateSpace.bounds.size;
    return MIN(t.width, t.height) < 500;
}

// Pause générique : plié, on fait croire au jeu qu'il devient inactif (comme quand on tire le
// centre de contrôle) ; déplié, qu'il redevient actif. Les moteurs savent déjà gérer ça.
static BOOL gEnSimulation = NO;
static BOOL gInactifSimule = NO;

static BOOL PauseGeneriqueVoulue(void) {
    // DÉSACTIVÉE PAR DÉFAUT : essayée le 22/11/2026 sur Bob l'éponge (winit), elle bloque le jeu
    // pour de bon. À n'activer (DuoPauseInactivite = YES) que pour un moteur où c'est vérifié.
    if (gCallback) return NO;
    return [NSBundle.mainBundle.infoDictionary[@"DuoPauseInactivite"] boolValue];
}

static void Appelle(id cible, SEL sel, id arg) {
    if (![cible respondsToSelector:sel]) return;
    void (*f)(id, SEL, id) = (void (*)(id, SEL, id))[(NSObject *)cible methodForSelector:sel];
    f(cible, sel, arg);
}

static void SimuleInactivite(BOOL inactif) {
    if (inactif == gInactifSimule || (inactif && !PauseGeneriqueVoulue())) return;
    gInactifSimule = inactif;
    gEnSimulation = YES;
    UIApplication *app = UIApplication.sharedApplication;
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    UIWindowScene *sc = SceneActive();
    id ds = sc.delegate;
    SEL selScene = inactif ? @selector(sceneWillResignActive:) : @selector(sceneDidBecomeActive:);
    SEL selApp = inactif ? @selector(applicationWillResignActive:) : @selector(applicationDidBecomeActive:);
    // Le délégué de scène d'abord (DuoScenes relaie lui-même au délégué d'application) ;
    // sinon le délégué d'application directement.
    if (sc && [ds respondsToSelector:selScene]) Appelle(ds, selScene, sc);
    else Appelle(app.delegate, selApp, app);
    if (sc) [nc postNotificationName:(inactif ? UISceneWillDeactivateNotification : UISceneDidActivateNotification) object:sc];
    [nc postNotificationName:(inactif ? UIApplicationWillResignActiveNotification : UIApplicationDidBecomeActiveNotification) object:app];
    gEnSimulation = NO;
    NSLog(@"[DuoPliure] jeu %@", inactif ? @"mis en pause (inactivité simulée)" : @"relancé");
}

static void Applique(void) {
    BOOL plie = CalculePlie();
    UIWindowScene *sc = SceneActive();
    if (plie && sc) {
        if (!gOverlay || gOverlay.windowScene != sc) {
            gOverlay.hidden = YES;
            gOverlay = [[UIWindow alloc] initWithWindowScene:sc];
            gOverlay.windowLevel = UIWindowLevelAlert + 100;
            gOverlay.rootViewController = [DuoPliureVC new];
        }
        gOverlay.hidden = NO;
    } else if (gOverlay) {
        gOverlay.hidden = YES; gOverlay = nil;
    }
    if (plie == gPlie) return;
    gPlie = plie;
    NSLog(@"[DuoPliure] %@", plie ? @"plié : jeu masqué" : @"déplié : jeu visible");
    if (gCallback) gCallback(plie ? 1 : 0);
    SimuleInactivite(plie);
    [NSNotificationCenter.defaultCenter postNotificationName:@"DuoPliureChanged" object:nil
                                                    userInfo:@{@"plie": @(plie)}];
}

static void Attache(UIWindow *w) {
    if (!w || w == gOverlay || objc_getAssociatedObject(w, &kCleInteraction)) return;
    Class C = NSClassFromString(@"UIHingeInteraction");
    if (!C) return;
    void (^handler)(id, id) = ^(id interaction, id update) {
        id hinge = nil;
        @try { hinge = [update valueForKey:@"hinge"]; } @catch (id e) {}
        NSInteger st = -1;
        if (hinge) { @try { st = [[hinge valueForKey:@"status"] integerValue]; } @catch (id e) {} }
        if (st == 0) st = -1;
        gStatutCharniere = st;
        NSLog(@"[DuoPliure] charnière : statut %ld", (long)st);
        Applique();
    };
    SEL sel = NSSelectorFromString(@"initWithUpdateHandler:");
    if (![C instancesRespondToSelector:sel]) return;
    id inter = ((id (*)(id, SEL, id))objc_msgSend)([C alloc], sel, handler);
    if (!inter) return;
    [w addInteraction:inter];
    objc_setAssociatedObject(w, &kCleInteraction, inter, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void Rafraichit(void) {
    if (!EstUnDuo()) return;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)s).windows) Attache(w);
    }
    Applique();
}

__attribute__((constructor)) static void DuoPliureInstalle(void) {
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    for (NSNotificationName n in @[UIApplicationDidBecomeActiveNotification,
                                   UIWindowDidBecomeKeyNotification,
                                   UIWindowDidBecomeVisibleNotification,
                                   UISceneDidActivateNotification,
                                   UIDeviceOrientationDidChangeNotification]) {
        [nc addObserverForName:n object:nil queue:NSOperationQueue.mainQueue
                    usingBlock:^(NSNotification *note) {
            if (gEnSimulation) return;                      // nos propres annonces
            BOOL vraiRetour = [note.name isEqualToString:UIApplicationDidBecomeActiveNotification];
            dispatch_async(dispatch_get_main_queue(), ^{
                Rafraichit();
                // L'app revient réellement au premier plan alors que le Duo est encore plié :
                // le moteur vient de reprendre, on le remet en pause.
                if (vraiRetour && gPlie && gInactifSimule) { gInactifSimule = NO; SimuleInactivite(YES); }
            });
        }];
    }
}
