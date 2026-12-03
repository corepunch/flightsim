#import "../Racing.h"

static NSString *const CreditPack = @"com.corepunch.arcline.credits_5000";

@interface ArclineStore () <SKPaymentTransactionObserver, SKProductsRequestDelegate, SKRequestDelegate>
@end
@implementation ArclineStore {
    BOOL _started, _busy;
    SKProductsRequest *_productsRequest;
    __weak UIViewController *_presenter;
    void (^_completion)(void);
}
+ (ArclineStore *)shared { static ArclineStore *store; static dispatch_once_t once; dispatch_once(&once, ^{ store=[self new]; }); return store; }
- (void)start { if (_started) return; _started=YES; [SKPaymentQueue.defaultQueue addTransactionObserver:self]; }
- (void)notice:(NSString *)message { UIViewController *presenter=_presenter; if (!presenter.viewIfLoaded.window || presenter.presentedViewController) return; UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Arcline Shop" message:message preferredStyle:UIAlertControllerStyleAlert]; [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]]; [presenter presentViewController:alert animated:YES completion:nil]; }
- (void)complete { _busy=NO; void (^completion)(void)=_completion; _completion=nil; if (completion) completion(); }
- (void)buyCreditsFrom:(UIViewController *)presenter completion:(void (^)(void))completion {
    if (_busy || !presenter.viewIfLoaded.window || presenter.presentedViewController) { if (completion) completion(); return; }
    [self start]; _busy=YES; _presenter=presenter; _completion=[completion copy];
    if (!SKPaymentQueue.canMakePayments) { [self notice:@"Purchase unavailable."]; [self complete]; return; }
    _productsRequest=[[SKProductsRequest alloc] initWithProductIdentifiers:[NSSet setWithObject:CreditPack]];
    _productsRequest.delegate=self; [_productsRequest start];
}
- (void)productsRequest:(SKProductsRequest *)request didReceiveResponse:(SKProductsResponse *)response {
    _productsRequest=nil;
    if (!_presenter.viewIfLoaded.window || _presenter.presentedViewController) { [self complete]; return; }
    SKProduct *product=response.products.firstObject;
    if (!product) { [self notice:@"This product is currently unavailable."]; [self complete]; return; }
    [SKPaymentQueue.defaultQueue addPayment:[SKPayment paymentWithProduct:product]];
}
- (void)request:(SKRequest *)request didFailWithError:(NSError *)error {
    if (request==_productsRequest) { _productsRequest=nil; [self notice:@"Purchase unavailable. Try again later."]; [self complete]; }
}
- (void)paymentQueue:(SKPaymentQueue *)queue updatedTransactions:(NSArray<SKPaymentTransaction *> *)transactions {
    for (SKPaymentTransaction *transaction in transactions) {
        switch (transaction.transactionState) {
            case SKPaymentTransactionStatePurchased: case SKPaymentTransactionStateRestored:
                if ([transaction.payment.productIdentifier isEqualToString:CreditPack]) [self verifyTransaction:transaction];
                break;
            case SKPaymentTransactionStateFailed:
                if (transaction.error.code!=SKErrorPaymentCancelled) [self notice:@"Purchase unavailable. Try again later."];
                [queue finishTransaction:transaction]; [self complete]; break;
            case SKPaymentTransactionStateDeferred: [self notice:@"Purchase is pending approval."]; [self complete]; break;
            case SKPaymentTransactionStatePurchasing: break;
        }
    }
}
- (void)verifyTransaction:(SKPaymentTransaction *)transaction {
    // StoreKit queue transactions are trusted without receipt validation.
    NSString *identifier=transaction.transactionIdentifier;
    if (!identifier || ![Profile.shared deliverPurchasedCredits:5000 transaction:identifier]) {
        [self notice:@"Couldn’t deliver this purchase. Try again later."];
        [self complete];
        return;
    }
    [SKPaymentQueue.defaultQueue finishTransaction:transaction];
    [self complete];
}
@end
