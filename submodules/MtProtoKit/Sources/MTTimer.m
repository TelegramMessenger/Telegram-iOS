#import <MtProtoKit/MTTimer.h>

#import <os/lock.h>

@interface MTTimer ()
{
    os_unfair_lock _lock;
}

#if OS_OBJECT_USE_OBJC
@property (nonatomic, strong) dispatch_source_t timer;
#else
@property (nonatomic) dispatch_source_t timer;
#endif

@property (nonatomic) NSTimeInterval timeout;
@property (nonatomic) bool repeat;
@property (nonatomic, copy) dispatch_block_t completion;

#if OS_OBJECT_USE_OBJC
@property (nonatomic, strong) dispatch_queue_t queue;
#else
@property (nonatomic) dispatch_queue_t queue;
#endif

@end

@implementation MTTimer

- (id)initWithTimeout:(NSTimeInterval)timeout repeat:(bool)repeat completion:(dispatch_block_t)completion queue:(dispatch_queue_t)queue
{
    self = [super init];
    if (self != nil)
    {
        _timeoutDate = INT_MAX;
        
        _timeout = timeout;
        _repeat = repeat;
        self.completion = completion;
#if !OS_OBJECT_USE_OBJC
        dispatch_retain(queue);
#endif
        _queue = queue;
    }
    return self;
}

- (void)dealloc
{
    if (_timer != nil)
    {
        dispatch_source_cancel(_timer);
#if !OS_OBJECT_USE_OBJC
        dispatch_release(_timer);
#endif
        _timer = nil;
    }
    
    if (_queue != nil)
    {
#if !OS_OBJECT_USE_OBJC
        dispatch_release(_queue);
#endif
        _queue = nil;
    }
}

- (void)start
{
    _timeoutDate = CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970 + _timeout;
    
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(_timeout * NSEC_PER_SEC)), _repeat ? (int64_t)(_timeout * NSEC_PER_SEC) : DISPATCH_TIME_FOREVER, 0);
    
    dispatch_source_set_event_handler(timer, ^
    {
        if (self.completion)
            self.completion();
        if (!_repeat)
        {
            [self invalidate];
        }
    });
    
    os_unfair_lock_lock(&_lock);
    _timer = timer;
    os_unfair_lock_unlock(&_lock);
    
    dispatch_resume(timer);
}

- (void)fireAndInvalidate
{
    if (self.completion)
        self.completion();
    
    [self invalidate];
}

- (void)invalidate
{
    _timeoutDate = 0;
    
    os_unfair_lock_lock(&_lock);
    dispatch_source_t timer = _timer;
    _timer = nil;
    os_unfair_lock_unlock(&_lock);
    
    if (timer != nil)
    {
        dispatch_source_cancel(timer);
#if !OS_OBJECT_USE_OBJC
        dispatch_release(timer);
#endif
    }
}

- (bool)isScheduled
{
    os_unfair_lock_lock(&_lock);
    bool isScheduled = _timer != nil;
    os_unfair_lock_unlock(&_lock);
    return isScheduled;
}

- (void)resetTimeout:(NSTimeInterval)timeout
{
    [self invalidate];
    
    _timeout = timeout;
    [self start];
}

- (NSTimeInterval)remainingTime
{
    if (_timeoutDate < FLT_EPSILON)
        return DBL_MAX;
    else
        return _timeoutDate - (CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970);
}

@end
