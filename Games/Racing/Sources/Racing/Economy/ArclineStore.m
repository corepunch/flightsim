#import "../Racing.h"

static NSString *const CreditPack = @"com.corepunch.arcline.credits_5000";

@interface ArclineStore () <SKPaymentTransactionObserver, SKProductsRequestDelegate, SKRequestDelegate>
@end
@implementation ArclineStore {
    BOOL _started, _busy;
    SKProductsRequest *_productsRequest;
    SKReceiptRefreshRequest *_receiptRequest;
    NSMutableSet<NSString *> *_verifying;
    __weak UIViewController *_presenter;
    void (^_completion)(void);
}
+ (ArclineStore *)shared { static ArclineStore *store; static dispatch_once_t once; dispatch_once(&once, ^{ store=[self new]; }); return store; }
- (instancetype)init { if ((self=[super init])) _verifying=[NSMutableSet set]; return self; }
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
    else if (request==_receiptRequest) { _receiptRequest=nil; [self notice:@"Couldn’t deliver this purchase. Try again later."]; [self complete]; }
}
- (void)requestDidFinish:(SKRequest *)request {
    if (request==_receiptRequest) { _receiptRequest=nil; for (SKPaymentTransaction *transaction in SKPaymentQueue.defaultQueue.transactions) if (transaction.transactionState==SKPaymentTransactionStatePurchased || transaction.transactionState==SKPaymentTransactionStateRestored) [self verifyTransaction:transaction]; }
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
    NSString *identifier=transaction.transactionIdentifier;
    if (!identifier || [_verifying containsObject:identifier]) return;
    NSData *receipt=[NSData dataWithContentsOfURL:NSBundle.mainBundle.appStoreReceiptURL];
    if (!receipt.length) { if (!_receiptRequest) { _receiptRequest=[SKReceiptRefreshRequest new]; _receiptRequest.delegate=self; [_receiptRequest start]; } return; }
    [_verifying addObject:identifier];
    [self verifyReceipt:receipt transaction:transaction sandbox:NO];
}
- (void)verifyReceipt:(NSData *)receipt transaction:(SKPaymentTransaction *)transaction sandbox:(BOOL)sandbox {
    NSURL *url=[NSURL URLWithString:sandbox ? @"https://sandbox.itunes.apple.com/verifyReceipt" : @"https://buy.itunes.apple.com/verifyReceipt"];
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:url]; request.HTTPMethod=@"POST"; [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    request.HTTPBody=[NSJSONSerialization dataWithJSONObject:@{@"receipt-data":[receipt base64EncodedStringWithOptions:0]} options:0 error:nil];
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        id parsed=data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSDictionary *json=[parsed isKindOfClass:NSDictionary.class] ? parsed : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([json isKindOfClass:NSDictionary.class] && [json[@"status"] integerValue]==21007 && !sandbox) { [self verifyReceipt:receipt transaction:transaction sandbox:YES]; return; }
            [self->_verifying removeObject:transaction.transactionIdentifier];
            NSDictionary *r=[json isKindOfClass:NSDictionary.class] ? json[@"receipt"] : nil;
            BOOL verified=[json[@"status"] isKindOfClass:NSNumber.class] && [json[@"status"] integerValue]==0 && [r isKindOfClass:NSDictionary.class] && [r[@"bundle_id"] isEqualToString:NSBundle.mainBundle.bundleIdentifier];
            NSDictionary *item=nil;
            if (verified && [r[@"in_app"] isKindOfClass:NSArray.class]) for (id candidate in r[@"in_app"]) {
                if ([candidate isKindOfClass:NSDictionary.class] && [candidate[@"product_id"] isEqualToString:CreditPack] && [candidate[@"transaction_id"] isEqualToString:transaction.transactionIdentifier]) { item=candidate; break; }
            }
            if (!item) { [self notice:@"Couldn’t deliver this purchase. Try again later."]; [self complete]; return; }
            BOOL revoked=item[@"cancellation_date"] != nil;
            if (!revoked && ![Profile.shared deliverPurchasedCredits:5000 transaction:transaction.transactionIdentifier]) { [self notice:@"Couldn’t deliver this purchase. Try again later."]; [self complete]; return; }
            [SKPaymentQueue.defaultQueue finishTransaction:transaction]; [self complete];
        });
    }] resume];
}
@end
