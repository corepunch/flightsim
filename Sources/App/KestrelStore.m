#import "App.h"
#if TARGET_OS_IOS
#import <StoreKit/StoreKit.h>

static NSString *const Campaign = @"com.corepunch.spacefight.free.campaign";
static NSString *const Hosting = @"com.corepunch.spacefight.free.lan-host";
static NSString *const Credits = @"com.corepunch.spacefight.credits_5000";

typedef void (^StoreProductCompletion)(SKProduct *product);

@interface StoreProductRequest : NSObject <SKProductsRequestDelegate>
@property (nonatomic, strong) SKProductsRequest *request;
@property (nonatomic, copy) StoreProductCompletion completion;
@end
@implementation StoreProductRequest
- (void)productsRequest:(SKProductsRequest *)request didReceiveResponse:(SKProductsResponse *)response {
    StoreProductCompletion completion = self.completion; self.completion = nil;
    if (completion) completion(response.products.firstObject);
}
- (void)request:(SKRequest *)request didFailWithError:(NSError *)error {
    StoreProductCompletion completion = self.completion; self.completion = nil;
    if (completion) completion(nil);
}
@end

@interface KestrelStore : NSObject <SKPaymentTransactionObserver>
@property (nonatomic, strong) NSMutableSet<StoreProductRequest *> *requests;
@property (nonatomic, strong) NSLock *lock;
@property (nonatomic, strong) NSURL *entitlementsURL;
@property (nonatomic, copy) NSSet<NSString *> *owned;
@property (nonatomic) BOOL entitlementsReadable;
@property (nonatomic, copy) BOOL (^delivery)(NSInteger, NSString *);
@property (nonatomic, copy) void (^creditCompletion)(NSInteger);
@property (nonatomic, weak) UIViewController *presenter;
@property (nonatomic, copy) NSArray<NSString *> *labels;
@property (nonatomic, copy) NSString *purchaseID;
@property (nonatomic, strong) NSHashTable<SKPaymentTransaction *> *previousTransactions;
@property (nonatomic) BOOL started;
@property (nonatomic) BOOL busy;
@property (nonatomic) BOOL restoring;
@property (nonatomic) BOOL restoreDeliveryFailed;
@end

@implementation KestrelStore
+ (instancetype)shared {
    static KestrelStore *store; static dispatch_once_t once;
    dispatch_once(&once, ^{ store = [self new]; }); return store;
}
- (instancetype)init {
    if ((self = [super init])) {
        _requests = [NSMutableSet set]; _lock = [NSLock new];
        NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
        _entitlementsURL = [support URLByAppendingPathComponent:@"store-entitlements.json"];
        NSError *error = nil;
        NSData *bytes = [NSData dataWithContentsOfURL:_entitlementsURL options:0 error:&error];
        id value = bytes ? [NSJSONSerialization JSONObjectWithData:bytes options:0 error:&error] : nil;
        _entitlementsReadable = [value isKindOfClass:NSArray.class] ||
            (!bytes && error.code == NSFileReadNoSuchFileError && [error.domain isEqualToString:NSCocoaErrorDomain]);
        NSMutableSet *owned = [NSMutableSet set];
        if ([value isKindOfClass:NSArray.class]) for (id product in value) {
            if ([product isKindOfClass:NSString.class]) [owned addObject:product];
            else _entitlementsReadable = NO;
        }
        _owned = _entitlementsReadable ? [owned copy] : [NSSet set];
    }
    return self;
}
- (BOOL)owns:(NSString *)product {
    [self.lock lock]; BOOL result = [self.owned containsObject:product]; [self.lock unlock]; return result;
}
- (BOOL)saveOwned:(NSSet<NSString *> *)owned {
    if (!self.entitlementsReadable || !self.entitlementsURL) return NO;
    NSError *error = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:owned.allObjects options:0 error:&error];
    if (!data || ![NSFileManager.defaultManager createDirectoryAtURL:self.entitlementsURL.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:&error] ||
        ![data writeToURL:self.entitlementsURL options:NSDataWritingAtomic error:&error]) {
        NSLog(@"Cannot save store entitlements: %@", error.localizedDescription); return NO;
    }
    [self.lock lock]; self.owned = owned; [self.lock unlock];
    return YES;
}
- (void)fetch:(NSString *)product completion:(StoreProductCompletion)completion {
    StoreProductRequest *operation = [StoreProductRequest new];
    operation.request = [[SKProductsRequest alloc] initWithProductIdentifiers:[NSSet setWithObject:product]];
    operation.request.delegate = operation;
    [self.requests addObject:operation];
    __weak KestrelStore *weakSelf = self;
    __weak StoreProductRequest *weakOperation = operation;
    operation.completion = ^(SKProduct *value) {
        KestrelStore *store = weakSelf; StoreProductRequest *finished = weakOperation;
        dispatch_async(dispatch_get_main_queue(), ^{ if (finished) [store.requests removeObject:finished]; completion(value); });
    };
    [operation.request start];
}
- (void)mergeReceipt {
    NSURL *url = NSBundle.mainBundle.appStoreReceiptURL;
    NSData *receipt = url ? [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:nil] : nil;
    NSSet<NSString *> *products = StoreReceiptProducts(receipt);
    if (!products) return;
    NSMutableSet *owned = [self.owned mutableCopy];
    if ([products containsObject:Campaign]) [owned addObject:Campaign];
    if ([products containsObject:Hosting]) [owned addObject:Hosting];
    if (![owned isEqualToSet:self.owned] && ![self saveOwned:owned]) {
        [self.lock lock]; self.owned = owned; [self.lock unlock];
    }
}
- (void)start:(BOOL (^)(NSInteger, NSString *))delivery {
    if (delivery) self.delivery = delivery;
    if (self.started) { [self refresh]; return; }
    self.started = YES;
    [self mergeReceipt];
    [[SKPaymentQueue defaultQueue] addTransactionObserver:self];
}
- (void)refresh {
    if (!self.started) return;
    [self mergeReceipt];
    [self paymentQueue:SKPaymentQueue.defaultQueue updatedTransactions:SKPaymentQueue.defaultQueue.transactions];
}
- (void)notice:(NSString *)message {
    UIViewController *presenter = self.presenter; NSArray *labels = self.labels;
    if (!presenter.viewIfLoaded.window || !labels) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:labels[0] message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:labels[3] style:UIAlertActionStyleCancel handler:nil]];
    if (presenter.presentedViewController) [presenter.presentedViewController dismissViewControllerAnimated:YES completion:^{ [presenter presentViewController:alert animated:YES completion:nil]; }];
    else [presenter presentViewController:alert animated:YES completion:nil];
}
- (BOOL)available:(UIViewController *)presenter { return presenter.viewIfLoaded.window && !presenter.presentedViewController; }
- (void)enqueueProduct:(SKProduct *)product {
    self.purchaseID = product.productIdentifier;
    self.previousTransactions = [NSHashTable hashTableWithOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality];
    for (SKPaymentTransaction *transaction in SKPaymentQueue.defaultQueue.transactions) [self.previousTransactions addObject:transaction];
    [[SKPaymentQueue defaultQueue] addPayment:[SKPayment paymentWithProduct:product]];
}
- (void)buyCredits:(UIViewController *)presenter completion:(void (^)(NSInteger))completion {
    if (self.busy || ![self available:presenter]) { completion(0); return; }
    self.busy = YES;
    [self fetch:Credits completion:^(SKProduct *product) {
        if (![self available:presenter]) { self.busy = NO; completion(0); return; }
        if (!product || ![SKPaymentQueue canMakePayments]) { self.busy = NO; completion(2); return; }
        self.creditCompletion = completion;
        [self enqueueProduct:product];
    }];
}
- (void)offer:(NSString *)productID presenter:(UIViewController *)presenter labels:(NSArray<NSString *> *)labels {
    if (self.busy || ![self available:presenter] || labels.count < 8 || [self owns:productID]) return;
    self.busy = YES;
    [self fetch:productID completion:^(SKProduct *product) {
        if ([self owns:productID] || ![self available:presenter]) { self.busy = NO; return; }
        self.presenter = presenter; self.labels = labels;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:labels[0] message:product ? labels[1] : labels[4] preferredStyle:UIAlertControllerStyleAlert];
        if (product) {
            NSNumberFormatter *formatter = [NSNumberFormatter new]; formatter.numberStyle = NSNumberFormatterCurrencyStyle; formatter.locale = product.priceLocale;
            NSString *price = [formatter stringFromNumber:product.price] ?: product.price.stringValue;
            [alert addAction:[UIAlertAction actionWithTitle:price style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                if (![SKPaymentQueue canMakePayments]) { self.busy = NO; [self notice:labels[4]]; return; }
                [self enqueueProduct:product];
            }]];
        }
        [alert addAction:[UIAlertAction actionWithTitle:labels[2] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            self.purchaseID = productID; self.restoring = YES; self.restoreDeliveryFailed = NO;
            [[SKPaymentQueue defaultQueue] restoreCompletedTransactions];
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:labels[3] style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) { self.busy = NO; }]];
        [presenter presentViewController:alert animated:YES completion:nil];
    }];
}
- (void)complete:(NSInteger)result transaction:(SKPaymentTransaction *)transaction {
    if (self.restoring || [self.previousTransactions containsObject:transaction] ||
        ![self.purchaseID isEqualToString:transaction.payment.productIdentifier]) return;
    void (^completion)(NSInteger) = self.creditCompletion;
    self.creditCompletion = nil; self.purchaseID = nil; self.previousTransactions = nil; self.busy = NO;
    if (completion) completion(result);
    else if (result == 1) [self notice:self.labels[5]];
    else if (result == 2) [self notice:self.labels[4]];
}
- (void)paymentQueue:(SKPaymentQueue *)queue updatedTransactions:(NSArray<SKPaymentTransaction *> *)transactions {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self paymentQueue:queue updatedTransactions:transactions]; }); return;
    }
    for (SKPaymentTransaction *transaction in transactions) {
        NSString *product = transaction.payment.productIdentifier;
        switch (transaction.transactionState) {
        case SKPaymentTransactionStatePurchasing: break;
        case SKPaymentTransactionStateDeferred: [self complete:1 transaction:transaction]; break;
        case SKPaymentTransactionStateFailed:
            [self complete:([transaction.error.domain isEqualToString:SKErrorDomain] && transaction.error.code == SKErrorPaymentCancelled) ? 0 : 2 transaction:transaction];
            [queue finishTransaction:transaction]; break;
        case SKPaymentTransactionStatePurchased:
        case SKPaymentTransactionStateRestored: {
            // Trust StoreKit transactions and the receipt without verifying its signature.
            BOOL delivered = NO;
            if ([product isEqualToString:Credits]) {
                NSString *identifier = transaction.transactionState == SKPaymentTransactionStateRestored ? transaction.originalTransaction.transactionIdentifier : transaction.transactionIdentifier;
                delivered = identifier.length && self.delivery && self.delivery(5000, identifier);
            } else if ([product isEqualToString:Campaign] || [product isEqualToString:Hosting]) {
                delivered = [self saveOwned:[self.owned setByAddingObject:product]];
            } else break;
            if (delivered) [queue finishTransaction:transaction];
            else if (self.restoring && transaction.transactionState == SKPaymentTransactionStateRestored) self.restoreDeliveryFailed = YES;
            if (transaction.transactionState == SKPaymentTransactionStatePurchased) [self complete:delivered ? 0 : 2 transaction:transaction];
            break;
        }
        }
    }
}
- (void)paymentQueueRestoreCompletedTransactionsFinished:(SKPaymentQueue *)queue {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ [self paymentQueueRestoreCompletedTransactionsFinished:queue]; }); return; }
    if (!self.restoring) return;
    NSString *product = self.purchaseID; self.purchaseID = nil; self.busy = NO; self.restoring = NO;
    [self notice:self.labels[self.restoreDeliveryFailed ? 4 : ([self owns:product] ? 6 : 7)]];
}
- (void)paymentQueue:(SKPaymentQueue *)queue restoreCompletedTransactionsFailedWithError:(NSError *)error {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ [self paymentQueue:queue restoreCompletedTransactionsFailedWithError:error]; }); return; }
    if (self.restoring) { self.restoring = NO; self.purchaseID = nil; self.busy = NO; [self notice:self.labels[4]]; }
}
- (void)paymentQueue:(SKPaymentQueue *)queue didRevokeEntitlementsForProductIdentifiers:(NSArray<NSString *> *)products {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ [self paymentQueue:queue didRevokeEntitlementsForProductIdentifiers:products]; }); return; }
    NSMutableSet *remaining = [self.owned mutableCopy]; [remaining minusSet:[NSSet setWithArray:products]];
    if (![self saveOwned:remaining]) {
        [self.lock lock]; self.owned = remaining; [self.lock unlock];
    }
}
@end

@implementation KestrelPurchases
+ (void)start { dispatch_async(dispatch_get_main_queue(), ^{ [[KestrelStore shared] start:nil]; }); }
+ (void)startWithCreditDelivery:(BOOL (^)(NSInteger, uint64_t))delivery {
    [self startWithCreditIdentifierDelivery:^BOOL(NSInteger amount, NSString *identifier) {
        NSScanner *scanner = [NSScanner scannerWithString:identifier]; unsigned long long number = 0;
        return [scanner scanUnsignedLongLong:&number] && scanner.isAtEnd && delivery(amount, number);
    }];
}
+ (void)startWithCreditIdentifierDelivery:(BOOL (^)(NSInteger, NSString *))delivery { dispatch_async(dispatch_get_main_queue(), ^{ [[KestrelStore shared] start:delivery]; }); }
+ (void)refresh { dispatch_async(dispatch_get_main_queue(), ^{ [[KestrelStore shared] refresh]; }); }
+ (BOOL)ownsCampaign { return [[KestrelStore shared] owns:Campaign]; }
+ (BOOL)ownsHosting { return [[KestrelStore shared] owns:Hosting]; }
+ (void)buyCreditsFrom:(UIViewController *)presenter completion:(void (^)(NSInteger))completion { dispatch_async(dispatch_get_main_queue(), ^{ [[KestrelStore shared] buyCredits:presenter completion:completion]; }); }
+ (void)creditPriceWithCompletion:(void (^)(NSString *))completion {
    dispatch_async(dispatch_get_main_queue(), ^{ [[KestrelStore shared] fetch:Credits completion:^(SKProduct *product) {
        NSNumberFormatter *formatter = [NSNumberFormatter new]; formatter.numberStyle = NSNumberFormatterCurrencyStyle; formatter.locale = product.priceLocale;
        completion(product ? [formatter stringFromNumber:product.price] : nil);
    }]; });
}
+ (void)offerCampaignFrom:(UIViewController *)presenter labels:(NSArray<NSString *> *)labels { dispatch_async(dispatch_get_main_queue(), ^{ [[KestrelStore shared] offer:Campaign presenter:presenter labels:labels]; }); }
+ (void)offerHostingFrom:(UIViewController *)presenter labels:(NSArray<NSString *> *)labels { dispatch_async(dispatch_get_main_queue(), ^{ [[KestrelStore shared] offer:Hosting presenter:presenter labels:labels]; }); }
@end
#endif
