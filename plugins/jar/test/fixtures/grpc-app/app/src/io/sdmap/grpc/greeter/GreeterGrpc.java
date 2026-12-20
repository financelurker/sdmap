// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
//
// Generated from proto/greeter.proto by protoc 37.0 (protobuf 4.37.0) with
// protoc-gen-grpc-java 1.86.0; only this header was added.

package io.sdmap.grpc.greeter;

import static io.grpc.MethodDescriptor.generateFullMethodName;

/**
 */
@io.grpc.stub.annotations.GrpcGenerated
public final class GreeterGrpc {

  private GreeterGrpc() {}

  public static final java.lang.String SERVICE_NAME = "io.sdmap.greeter.v1.Greeter";

  // Static method descriptors that strictly reflect the proto.
  private static volatile io.grpc.MethodDescriptor<io.sdmap.grpc.greeter.HelloRequest,
      io.sdmap.grpc.greeter.HelloReply> getSayHelloMethod;

  @io.grpc.stub.annotations.RpcMethod(
      fullMethodName = SERVICE_NAME + '/' + "SayHello",
      requestType = io.sdmap.grpc.greeter.HelloRequest.class,
      responseType = io.sdmap.grpc.greeter.HelloReply.class,
      methodType = io.grpc.MethodDescriptor.MethodType.UNARY)
  public static io.grpc.MethodDescriptor<io.sdmap.grpc.greeter.HelloRequest,
      io.sdmap.grpc.greeter.HelloReply> getSayHelloMethod() {
    io.grpc.MethodDescriptor<io.sdmap.grpc.greeter.HelloRequest, io.sdmap.grpc.greeter.HelloReply> getSayHelloMethod;
    if ((getSayHelloMethod = GreeterGrpc.getSayHelloMethod) == null) {
      synchronized (GreeterGrpc.class) {
        if ((getSayHelloMethod = GreeterGrpc.getSayHelloMethod) == null) {
          GreeterGrpc.getSayHelloMethod = getSayHelloMethod =
              io.grpc.MethodDescriptor.<io.sdmap.grpc.greeter.HelloRequest, io.sdmap.grpc.greeter.HelloReply>newBuilder()
              .setType(io.grpc.MethodDescriptor.MethodType.UNARY)
              .setFullMethodName(generateFullMethodName(SERVICE_NAME, "SayHello"))
              .setSampledToLocalTracing(true)
              .setRequestMarshaller(io.grpc.protobuf.ProtoUtils.marshaller(
                  io.sdmap.grpc.greeter.HelloRequest.getDefaultInstance()))
              .setResponseMarshaller(io.grpc.protobuf.ProtoUtils.marshaller(
                  io.sdmap.grpc.greeter.HelloReply.getDefaultInstance()))
              .setSchemaDescriptor(new GreeterMethodDescriptorSupplier("SayHello"))
              .build();
        }
      }
    }
    return getSayHelloMethod;
  }

  private static volatile io.grpc.MethodDescriptor<io.sdmap.grpc.greeter.HelloRequest,
      io.sdmap.grpc.greeter.HelloReply> getStreamGreetingsMethod;

  @io.grpc.stub.annotations.RpcMethod(
      fullMethodName = SERVICE_NAME + '/' + "StreamGreetings",
      requestType = io.sdmap.grpc.greeter.HelloRequest.class,
      responseType = io.sdmap.grpc.greeter.HelloReply.class,
      methodType = io.grpc.MethodDescriptor.MethodType.SERVER_STREAMING)
  public static io.grpc.MethodDescriptor<io.sdmap.grpc.greeter.HelloRequest,
      io.sdmap.grpc.greeter.HelloReply> getStreamGreetingsMethod() {
    io.grpc.MethodDescriptor<io.sdmap.grpc.greeter.HelloRequest, io.sdmap.grpc.greeter.HelloReply> getStreamGreetingsMethod;
    if ((getStreamGreetingsMethod = GreeterGrpc.getStreamGreetingsMethod) == null) {
      synchronized (GreeterGrpc.class) {
        if ((getStreamGreetingsMethod = GreeterGrpc.getStreamGreetingsMethod) == null) {
          GreeterGrpc.getStreamGreetingsMethod = getStreamGreetingsMethod =
              io.grpc.MethodDescriptor.<io.sdmap.grpc.greeter.HelloRequest, io.sdmap.grpc.greeter.HelloReply>newBuilder()
              .setType(io.grpc.MethodDescriptor.MethodType.SERVER_STREAMING)
              .setFullMethodName(generateFullMethodName(SERVICE_NAME, "StreamGreetings"))
              .setSampledToLocalTracing(true)
              .setRequestMarshaller(io.grpc.protobuf.ProtoUtils.marshaller(
                  io.sdmap.grpc.greeter.HelloRequest.getDefaultInstance()))
              .setResponseMarshaller(io.grpc.protobuf.ProtoUtils.marshaller(
                  io.sdmap.grpc.greeter.HelloReply.getDefaultInstance()))
              .setSchemaDescriptor(new GreeterMethodDescriptorSupplier("StreamGreetings"))
              .build();
        }
      }
    }
    return getStreamGreetingsMethod;
  }

  private static volatile io.grpc.MethodDescriptor<io.sdmap.grpc.greeter.HelloRequest,
      io.sdmap.grpc.greeter.HelloReply> getCollectNamesMethod;

  @io.grpc.stub.annotations.RpcMethod(
      fullMethodName = SERVICE_NAME + '/' + "CollectNames",
      requestType = io.sdmap.grpc.greeter.HelloRequest.class,
      responseType = io.sdmap.grpc.greeter.HelloReply.class,
      methodType = io.grpc.MethodDescriptor.MethodType.CLIENT_STREAMING)
  public static io.grpc.MethodDescriptor<io.sdmap.grpc.greeter.HelloRequest,
      io.sdmap.grpc.greeter.HelloReply> getCollectNamesMethod() {
    io.grpc.MethodDescriptor<io.sdmap.grpc.greeter.HelloRequest, io.sdmap.grpc.greeter.HelloReply> getCollectNamesMethod;
    if ((getCollectNamesMethod = GreeterGrpc.getCollectNamesMethod) == null) {
      synchronized (GreeterGrpc.class) {
        if ((getCollectNamesMethod = GreeterGrpc.getCollectNamesMethod) == null) {
          GreeterGrpc.getCollectNamesMethod = getCollectNamesMethod =
              io.grpc.MethodDescriptor.<io.sdmap.grpc.greeter.HelloRequest, io.sdmap.grpc.greeter.HelloReply>newBuilder()
              .setType(io.grpc.MethodDescriptor.MethodType.CLIENT_STREAMING)
              .setFullMethodName(generateFullMethodName(SERVICE_NAME, "CollectNames"))
              .setSampledToLocalTracing(true)
              .setRequestMarshaller(io.grpc.protobuf.ProtoUtils.marshaller(
                  io.sdmap.grpc.greeter.HelloRequest.getDefaultInstance()))
              .setResponseMarshaller(io.grpc.protobuf.ProtoUtils.marshaller(
                  io.sdmap.grpc.greeter.HelloReply.getDefaultInstance()))
              .setSchemaDescriptor(new GreeterMethodDescriptorSupplier("CollectNames"))
              .build();
        }
      }
    }
    return getCollectNamesMethod;
  }

  private static volatile io.grpc.MethodDescriptor<io.sdmap.grpc.greeter.HelloRequest,
      io.sdmap.grpc.greeter.HelloReply> getChatMethod;

  @io.grpc.stub.annotations.RpcMethod(
      fullMethodName = SERVICE_NAME + '/' + "Chat",
      requestType = io.sdmap.grpc.greeter.HelloRequest.class,
      responseType = io.sdmap.grpc.greeter.HelloReply.class,
      methodType = io.grpc.MethodDescriptor.MethodType.BIDI_STREAMING)
  public static io.grpc.MethodDescriptor<io.sdmap.grpc.greeter.HelloRequest,
      io.sdmap.grpc.greeter.HelloReply> getChatMethod() {
    io.grpc.MethodDescriptor<io.sdmap.grpc.greeter.HelloRequest, io.sdmap.grpc.greeter.HelloReply> getChatMethod;
    if ((getChatMethod = GreeterGrpc.getChatMethod) == null) {
      synchronized (GreeterGrpc.class) {
        if ((getChatMethod = GreeterGrpc.getChatMethod) == null) {
          GreeterGrpc.getChatMethod = getChatMethod =
              io.grpc.MethodDescriptor.<io.sdmap.grpc.greeter.HelloRequest, io.sdmap.grpc.greeter.HelloReply>newBuilder()
              .setType(io.grpc.MethodDescriptor.MethodType.BIDI_STREAMING)
              .setFullMethodName(generateFullMethodName(SERVICE_NAME, "Chat"))
              .setSampledToLocalTracing(true)
              .setRequestMarshaller(io.grpc.protobuf.ProtoUtils.marshaller(
                  io.sdmap.grpc.greeter.HelloRequest.getDefaultInstance()))
              .setResponseMarshaller(io.grpc.protobuf.ProtoUtils.marshaller(
                  io.sdmap.grpc.greeter.HelloReply.getDefaultInstance()))
              .setSchemaDescriptor(new GreeterMethodDescriptorSupplier("Chat"))
              .build();
        }
      }
    }
    return getChatMethod;
  }

  /**
   * Creates a new async stub that supports all call types for the service
   */
  public static GreeterStub newStub(io.grpc.Channel channel) {
    io.grpc.stub.AbstractStub.StubFactory<GreeterStub> factory =
      new io.grpc.stub.AbstractStub.StubFactory<GreeterStub>() {
        @java.lang.Override
        public GreeterStub newStub(io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
          return new GreeterStub(channel, callOptions);
        }
      };
    return GreeterStub.newStub(factory, channel);
  }

  /**
   * Creates a new blocking-style stub that supports all types of calls on the service
   */
  public static GreeterBlockingV2Stub newBlockingV2Stub(
      io.grpc.Channel channel) {
    io.grpc.stub.AbstractStub.StubFactory<GreeterBlockingV2Stub> factory =
      new io.grpc.stub.AbstractStub.StubFactory<GreeterBlockingV2Stub>() {
        @java.lang.Override
        public GreeterBlockingV2Stub newStub(io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
          return new GreeterBlockingV2Stub(channel, callOptions);
        }
      };
    return GreeterBlockingV2Stub.newStub(factory, channel);
  }

  /**
   * Creates a new blocking-style stub that supports unary and streaming output calls on the service
   */
  public static GreeterBlockingStub newBlockingStub(
      io.grpc.Channel channel) {
    io.grpc.stub.AbstractStub.StubFactory<GreeterBlockingStub> factory =
      new io.grpc.stub.AbstractStub.StubFactory<GreeterBlockingStub>() {
        @java.lang.Override
        public GreeterBlockingStub newStub(io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
          return new GreeterBlockingStub(channel, callOptions);
        }
      };
    return GreeterBlockingStub.newStub(factory, channel);
  }

  /**
   * Creates a new ListenableFuture-style stub that supports unary calls on the service
   */
  public static GreeterFutureStub newFutureStub(
      io.grpc.Channel channel) {
    io.grpc.stub.AbstractStub.StubFactory<GreeterFutureStub> factory =
      new io.grpc.stub.AbstractStub.StubFactory<GreeterFutureStub>() {
        @java.lang.Override
        public GreeterFutureStub newStub(io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
          return new GreeterFutureStub(channel, callOptions);
        }
      };
    return GreeterFutureStub.newStub(factory, channel);
  }

  /**
   */
  public interface AsyncService {

    /**
     */
    default void sayHello(io.sdmap.grpc.greeter.HelloRequest request,
        io.grpc.stub.StreamObserver<io.sdmap.grpc.greeter.HelloReply> responseObserver) {
      io.grpc.stub.ServerCalls.asyncUnimplementedUnaryCall(getSayHelloMethod(), responseObserver);
    }

    /**
     */
    default void streamGreetings(io.sdmap.grpc.greeter.HelloRequest request,
        io.grpc.stub.StreamObserver<io.sdmap.grpc.greeter.HelloReply> responseObserver) {
      io.grpc.stub.ServerCalls.asyncUnimplementedUnaryCall(getStreamGreetingsMethod(), responseObserver);
    }

    /**
     */
    default io.grpc.stub.StreamObserver<io.sdmap.grpc.greeter.HelloRequest> collectNames(
        io.grpc.stub.StreamObserver<io.sdmap.grpc.greeter.HelloReply> responseObserver) {
      return io.grpc.stub.ServerCalls.asyncUnimplementedStreamingCall(getCollectNamesMethod(), responseObserver);
    }

    /**
     */
    default io.grpc.stub.StreamObserver<io.sdmap.grpc.greeter.HelloRequest> chat(
        io.grpc.stub.StreamObserver<io.sdmap.grpc.greeter.HelloReply> responseObserver) {
      return io.grpc.stub.ServerCalls.asyncUnimplementedStreamingCall(getChatMethod(), responseObserver);
    }
  }

  /**
   * Base class for the server implementation of the service Greeter.
   */
  public static abstract class GreeterImplBase
      implements io.grpc.BindableService, AsyncService {

    @java.lang.Override public final io.grpc.ServerServiceDefinition bindService() {
      return GreeterGrpc.bindService(this);
    }
  }

  /**
   * A stub to allow clients to do asynchronous rpc calls to service Greeter.
   */
  public static final class GreeterStub
      extends io.grpc.stub.AbstractAsyncStub<GreeterStub> {
    private GreeterStub(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      super(channel, callOptions);
    }

    @java.lang.Override
    protected GreeterStub build(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      return new GreeterStub(channel, callOptions);
    }

    /**
     */
    public void sayHello(io.sdmap.grpc.greeter.HelloRequest request,
        io.grpc.stub.StreamObserver<io.sdmap.grpc.greeter.HelloReply> responseObserver) {
      io.grpc.stub.ClientCalls.asyncUnaryCall(
          getChannel().newCall(getSayHelloMethod(), getCallOptions()), request, responseObserver);
    }

    /**
     */
    public void streamGreetings(io.sdmap.grpc.greeter.HelloRequest request,
        io.grpc.stub.StreamObserver<io.sdmap.grpc.greeter.HelloReply> responseObserver) {
      io.grpc.stub.ClientCalls.asyncServerStreamingCall(
          getChannel().newCall(getStreamGreetingsMethod(), getCallOptions()), request, responseObserver);
    }

    /**
     */
    public io.grpc.stub.StreamObserver<io.sdmap.grpc.greeter.HelloRequest> collectNames(
        io.grpc.stub.StreamObserver<io.sdmap.grpc.greeter.HelloReply> responseObserver) {
      return io.grpc.stub.ClientCalls.asyncClientStreamingCall(
          getChannel().newCall(getCollectNamesMethod(), getCallOptions()), responseObserver);
    }

    /**
     */
    public io.grpc.stub.StreamObserver<io.sdmap.grpc.greeter.HelloRequest> chat(
        io.grpc.stub.StreamObserver<io.sdmap.grpc.greeter.HelloReply> responseObserver) {
      return io.grpc.stub.ClientCalls.asyncBidiStreamingCall(
          getChannel().newCall(getChatMethod(), getCallOptions()), responseObserver);
    }
  }

  /**
   * A stub to allow clients to do synchronous rpc calls to service Greeter.
   */
  public static final class GreeterBlockingV2Stub
      extends io.grpc.stub.AbstractBlockingStub<GreeterBlockingV2Stub> {
    private GreeterBlockingV2Stub(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      super(channel, callOptions);
    }

    @java.lang.Override
    protected GreeterBlockingV2Stub build(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      return new GreeterBlockingV2Stub(channel, callOptions);
    }

    /**
     */
    public io.sdmap.grpc.greeter.HelloReply sayHello(io.sdmap.grpc.greeter.HelloRequest request) throws io.grpc.StatusException {
      return io.grpc.stub.ClientCalls.blockingV2UnaryCall(
          getChannel(), getSayHelloMethod(), getCallOptions(), request);
    }

    /**
     */
    @io.grpc.ExperimentalApi("https://github.com/grpc/grpc-java/issues/10918")
    public io.grpc.stub.BlockingClientCall<?, io.sdmap.grpc.greeter.HelloReply>
        streamGreetings(io.sdmap.grpc.greeter.HelloRequest request) {
      return io.grpc.stub.ClientCalls.blockingV2ServerStreamingCall(
          getChannel(), getStreamGreetingsMethod(), getCallOptions(), request);
    }

    /**
     */
    @io.grpc.ExperimentalApi("https://github.com/grpc/grpc-java/issues/10918")
    public io.grpc.stub.BlockingClientCall<io.sdmap.grpc.greeter.HelloRequest, io.sdmap.grpc.greeter.HelloReply>
        collectNames() {
      return io.grpc.stub.ClientCalls.blockingClientStreamingCall(
          getChannel(), getCollectNamesMethod(), getCallOptions());
    }

    /**
     */
    @io.grpc.ExperimentalApi("https://github.com/grpc/grpc-java/issues/10918")
    public io.grpc.stub.BlockingClientCall<io.sdmap.grpc.greeter.HelloRequest, io.sdmap.grpc.greeter.HelloReply>
        chat() {
      return io.grpc.stub.ClientCalls.blockingBidiStreamingCall(
          getChannel(), getChatMethod(), getCallOptions());
    }
  }

  /**
   * A stub to allow clients to do limited synchronous rpc calls to service Greeter.
   */
  public static final class GreeterBlockingStub
      extends io.grpc.stub.AbstractBlockingStub<GreeterBlockingStub> {
    private GreeterBlockingStub(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      super(channel, callOptions);
    }

    @java.lang.Override
    protected GreeterBlockingStub build(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      return new GreeterBlockingStub(channel, callOptions);
    }

    /**
     */
    public io.sdmap.grpc.greeter.HelloReply sayHello(io.sdmap.grpc.greeter.HelloRequest request) {
      return io.grpc.stub.ClientCalls.blockingUnaryCall(
          getChannel(), getSayHelloMethod(), getCallOptions(), request);
    }

    /**
     */
    public java.util.Iterator<io.sdmap.grpc.greeter.HelloReply> streamGreetings(
        io.sdmap.grpc.greeter.HelloRequest request) {
      return io.grpc.stub.ClientCalls.blockingServerStreamingCall(
          getChannel(), getStreamGreetingsMethod(), getCallOptions(), request);
    }
  }

  /**
   * A stub to allow clients to do ListenableFuture-style rpc calls to service Greeter.
   */
  public static final class GreeterFutureStub
      extends io.grpc.stub.AbstractFutureStub<GreeterFutureStub> {
    private GreeterFutureStub(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      super(channel, callOptions);
    }

    @java.lang.Override
    protected GreeterFutureStub build(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      return new GreeterFutureStub(channel, callOptions);
    }

    /**
     */
    public com.google.common.util.concurrent.ListenableFuture<io.sdmap.grpc.greeter.HelloReply> sayHello(
        io.sdmap.grpc.greeter.HelloRequest request) {
      return io.grpc.stub.ClientCalls.futureUnaryCall(
          getChannel().newCall(getSayHelloMethod(), getCallOptions()), request);
    }
  }

  private static final int METHODID_SAY_HELLO = 0;
  private static final int METHODID_STREAM_GREETINGS = 1;
  private static final int METHODID_COLLECT_NAMES = 2;
  private static final int METHODID_CHAT = 3;

  private static final class MethodHandlers<Req, Resp> implements
      io.grpc.stub.ServerCalls.UnaryMethod<Req, Resp>,
      io.grpc.stub.ServerCalls.ServerStreamingMethod<Req, Resp>,
      io.grpc.stub.ServerCalls.ClientStreamingMethod<Req, Resp>,
      io.grpc.stub.ServerCalls.BidiStreamingMethod<Req, Resp> {
    private final AsyncService serviceImpl;
    private final int methodId;

    MethodHandlers(AsyncService serviceImpl, int methodId) {
      this.serviceImpl = serviceImpl;
      this.methodId = methodId;
    }

    @java.lang.Override
    @java.lang.SuppressWarnings("unchecked")
    public void invoke(Req request, io.grpc.stub.StreamObserver<Resp> responseObserver) {
      switch (methodId) {
        case METHODID_SAY_HELLO:
          serviceImpl.sayHello((io.sdmap.grpc.greeter.HelloRequest) request,
              (io.grpc.stub.StreamObserver<io.sdmap.grpc.greeter.HelloReply>) responseObserver);
          break;
        case METHODID_STREAM_GREETINGS:
          serviceImpl.streamGreetings((io.sdmap.grpc.greeter.HelloRequest) request,
              (io.grpc.stub.StreamObserver<io.sdmap.grpc.greeter.HelloReply>) responseObserver);
          break;
        default:
          throw new AssertionError();
      }
    }

    @java.lang.Override
    @java.lang.SuppressWarnings("unchecked")
    public io.grpc.stub.StreamObserver<Req> invoke(
        io.grpc.stub.StreamObserver<Resp> responseObserver) {
      switch (methodId) {
        case METHODID_COLLECT_NAMES:
          return (io.grpc.stub.StreamObserver<Req>) serviceImpl.collectNames(
              (io.grpc.stub.StreamObserver<io.sdmap.grpc.greeter.HelloReply>) responseObserver);
        case METHODID_CHAT:
          return (io.grpc.stub.StreamObserver<Req>) serviceImpl.chat(
              (io.grpc.stub.StreamObserver<io.sdmap.grpc.greeter.HelloReply>) responseObserver);
        default:
          throw new AssertionError();
      }
    }
  }

  public static final io.grpc.ServerServiceDefinition bindService(AsyncService service) {
    return io.grpc.ServerServiceDefinition.builder(getServiceDescriptor())
        .addMethod(
          getSayHelloMethod(),
          io.grpc.stub.ServerCalls.asyncUnaryCall(
            new MethodHandlers<
              io.sdmap.grpc.greeter.HelloRequest,
              io.sdmap.grpc.greeter.HelloReply>(
                service, METHODID_SAY_HELLO)))
        .addMethod(
          getStreamGreetingsMethod(),
          io.grpc.stub.ServerCalls.asyncServerStreamingCall(
            new MethodHandlers<
              io.sdmap.grpc.greeter.HelloRequest,
              io.sdmap.grpc.greeter.HelloReply>(
                service, METHODID_STREAM_GREETINGS)))
        .addMethod(
          getCollectNamesMethod(),
          io.grpc.stub.ServerCalls.asyncClientStreamingCall(
            new MethodHandlers<
              io.sdmap.grpc.greeter.HelloRequest,
              io.sdmap.grpc.greeter.HelloReply>(
                service, METHODID_COLLECT_NAMES)))
        .addMethod(
          getChatMethod(),
          io.grpc.stub.ServerCalls.asyncBidiStreamingCall(
            new MethodHandlers<
              io.sdmap.grpc.greeter.HelloRequest,
              io.sdmap.grpc.greeter.HelloReply>(
                service, METHODID_CHAT)))
        .build();
  }

  private static abstract class GreeterBaseDescriptorSupplier
      implements io.grpc.protobuf.ProtoFileDescriptorSupplier, io.grpc.protobuf.ProtoServiceDescriptorSupplier {
    GreeterBaseDescriptorSupplier() {}

    @java.lang.Override
    public com.google.protobuf.Descriptors.FileDescriptor getFileDescriptor() {
      return io.sdmap.grpc.greeter.GreeterProto.getDescriptor();
    }

    @java.lang.Override
    public com.google.protobuf.Descriptors.ServiceDescriptor getServiceDescriptor() {
      return getFileDescriptor().findServiceByName("Greeter");
    }
  }

  private static final class GreeterFileDescriptorSupplier
      extends GreeterBaseDescriptorSupplier {
    GreeterFileDescriptorSupplier() {}
  }

  private static final class GreeterMethodDescriptorSupplier
      extends GreeterBaseDescriptorSupplier
      implements io.grpc.protobuf.ProtoMethodDescriptorSupplier {
    private final java.lang.String methodName;

    GreeterMethodDescriptorSupplier(java.lang.String methodName) {
      this.methodName = methodName;
    }

    @java.lang.Override
    public com.google.protobuf.Descriptors.MethodDescriptor getMethodDescriptor() {
      return getServiceDescriptor().findMethodByName(methodName);
    }
  }

  private static volatile io.grpc.ServiceDescriptor serviceDescriptor;

  public static io.grpc.ServiceDescriptor getServiceDescriptor() {
    io.grpc.ServiceDescriptor result = serviceDescriptor;
    if (result == null) {
      synchronized (GreeterGrpc.class) {
        result = serviceDescriptor;
        if (result == null) {
          serviceDescriptor = result = io.grpc.ServiceDescriptor.newBuilder(SERVICE_NAME)
              .setSchemaDescriptor(new GreeterFileDescriptorSupplier())
              .addMethod(getSayHelloMethod())
              .addMethod(getStreamGreetingsMethod())
              .addMethod(getCollectNamesMethod())
              .addMethod(getChatMethod())
              .build();
        }
      }
    }
    return result;
  }
}
