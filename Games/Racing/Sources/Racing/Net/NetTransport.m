#import "../Racing.h"
@implementation LoopbackLink {
    __weak LoopbackLink *_other;
    dispatch_queue_t _queue;
    void (^_receive)(NSData *);
}
- (instancetype)initWithQueue:(dispatch_queue_t)queue {
    if ((self = [super init]))
        _queue = queue;
    return self;
}
+ (void)pair:(dispatch_queue_t)aq bQueue:(dispatch_queue_t)bq a:(LoopbackLink **)a b:(LoopbackLink **)b {
    LoopbackLink *x = [[self alloc] initWithQueue:aq], *y = [[self alloc] initWithQueue:bq];
    x->_other = y;
    y->_other = x;
    *a = x;
    *b = y;
}
- (void)onReceive:(void (^)(NSData *))handler {
    _receive = [handler copy];
}
- (void)send:(NSData *)packet {
    LoopbackLink *other = _other;
    if (other)
        dispatch_async(other->_queue, ^{
          if (other->_receive)
              other->_receive(packet);
        });
}
- (void)close {
    dispatch_async(_queue, ^{
      self->_receive = nil;
    });
}
@end
static void UDPReceive(nw_connection_t connection, dispatch_queue_t queue, void (^handler)(NSData *),
                       BOOL (^stopped)(void), double retryDelay) {
    __weak nw_connection_t weakConnection = connection;
    nw_connection_receive_message(connection, ^(dispatch_data_t content, nw_content_context_t context, bool complete,
                                                nw_error_t error) {
      if (content && dispatch_data_get_size(content)) {
          NSMutableData *data = [NSMutableData data];
          dispatch_data_apply(content, ^bool(dispatch_data_t region, size_t offset, const void *buffer, size_t size) {
            [data appendBytes:buffer length:size];
            return true;
          });
          handler(data);
      }
      nw_connection_t current = weakConnection;
      if (!current || stopped())
          return;
      if (error)
          dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(retryDelay * NSEC_PER_SEC)), queue, ^{
            UDPReceive(current, queue, handler, stopped, retryDelay);
          });
      else
          UDPReceive(current, queue, handler, stopped, retryDelay);
    });
}
@implementation UDPLink {
    nw_connection_t _connection;
    dispatch_queue_t _queue;
    BOOL _stopped;
}
- (instancetype)initWithConnection:(nw_connection_t)connection {
    if ((self = [super init]))
        _connection = connection;
    return self;
}
- (nw_connection_t)connection {
    return _connection;
}
- (void)startQueue:(dispatch_queue_t)queue receive:(void (^)(NSData *))receive failed:(void (^)(NSString *))failed {
    [self startQueue:queue retryDelay:0.1 receive:receive failed:failed];
}
- (void)startQueue:(dispatch_queue_t)queue
        retryDelay:(double)retryDelay
           receive:(void (^)(NSData *))receive
            failed:(void (^)(NSString *))failed {
    _queue = queue;
    nw_connection_set_queue(_connection, queue);
    __weak UDPLink *weakSelf = self;
    nw_connection_set_state_changed_handler(_connection, ^(nw_connection_state_t state, nw_error_t error) {
      UDPLink *strong = weakSelf;
      if (!strong)
          return;
      if (state == nw_connection_state_failed || state == nw_connection_state_cancelled)
          strong->_stopped = YES;
      if (state == nw_connection_state_failed && failed) {
          NSError *reason = CFBridgingRelease(nw_error_copy_cf_error(error));
          failed(reason.description ?: @"Unknown error");
      }
    });
    nw_connection_start(_connection);
    UDPReceive(
        _connection, queue, receive,
        ^BOOL {
          UDPLink *strong = weakSelf;
          return !strong || strong->_stopped;
        },
        retryDelay);
}
- (void)send:(NSData *)packet {
    packet = [packet copy];
    dispatch_data_t data =
        dispatch_data_create(packet.bytes, packet.length, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
          (void)packet;
        });
    nw_connection_send(_connection, data, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, true,
                       ^(nw_error_t error){
                       });
}
- (void)close {
    nw_connection_t connection = _connection;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC),
                   _queue ?: dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
                     nw_connection_cancel(connection);
                   });
}
@end
