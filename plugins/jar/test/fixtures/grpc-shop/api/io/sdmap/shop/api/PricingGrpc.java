// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
//
// Generated from proto/shop.proto by protoc 37.0 (protobuf 4.37.0) with
// protoc-gen-grpc-java 1.86.0; only this header was added.

package io.sdmap.shop.api;

import static io.grpc.MethodDescriptor.generateFullMethodName;

/**
 */
@io.grpc.stub.annotations.GrpcGenerated
public final class PricingGrpc {

  private PricingGrpc() {}

  public static final java.lang.String SERVICE_NAME = "shop.v1.Pricing";

  // Static method descriptors that strictly reflect the proto.
  private static volatile io.grpc.MethodDescriptor<io.sdmap.shop.api.Basket,
      io.sdmap.shop.api.Quote> getGetQuoteMethod;

  @io.grpc.stub.annotations.RpcMethod(
      fullMethodName = SERVICE_NAME + '/' + "GetQuote",
      requestType = io.sdmap.shop.api.Basket.class,
      responseType = io.sdmap.shop.api.Quote.class,
      methodType = io.grpc.MethodDescriptor.MethodType.UNARY)
  public static io.grpc.MethodDescriptor<io.sdmap.shop.api.Basket,
      io.sdmap.shop.api.Quote> getGetQuoteMethod() {
    io.grpc.MethodDescriptor<io.sdmap.shop.api.Basket, io.sdmap.shop.api.Quote> getGetQuoteMethod;
    if ((getGetQuoteMethod = PricingGrpc.getGetQuoteMethod) == null) {
      synchronized (PricingGrpc.class) {
        if ((getGetQuoteMethod = PricingGrpc.getGetQuoteMethod) == null) {
          PricingGrpc.getGetQuoteMethod = getGetQuoteMethod =
              io.grpc.MethodDescriptor.<io.sdmap.shop.api.Basket, io.sdmap.shop.api.Quote>newBuilder()
              .setType(io.grpc.MethodDescriptor.MethodType.UNARY)
              .setFullMethodName(generateFullMethodName(SERVICE_NAME, "GetQuote"))
              .setSampledToLocalTracing(true)
              .setRequestMarshaller(io.grpc.protobuf.ProtoUtils.marshaller(
                  io.sdmap.shop.api.Basket.getDefaultInstance()))
              .setResponseMarshaller(io.grpc.protobuf.ProtoUtils.marshaller(
                  io.sdmap.shop.api.Quote.getDefaultInstance()))
              .setSchemaDescriptor(new PricingMethodDescriptorSupplier("GetQuote"))
              .build();
        }
      }
    }
    return getGetQuoteMethod;
  }

  /**
   * Creates a new async stub that supports all call types for the service
   */
  public static PricingStub newStub(io.grpc.Channel channel) {
    io.grpc.stub.AbstractStub.StubFactory<PricingStub> factory =
      new io.grpc.stub.AbstractStub.StubFactory<PricingStub>() {
        @java.lang.Override
        public PricingStub newStub(io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
          return new PricingStub(channel, callOptions);
        }
      };
    return PricingStub.newStub(factory, channel);
  }

  /**
   * Creates a new blocking-style stub that supports all types of calls on the service
   */
  public static PricingBlockingV2Stub newBlockingV2Stub(
      io.grpc.Channel channel) {
    io.grpc.stub.AbstractStub.StubFactory<PricingBlockingV2Stub> factory =
      new io.grpc.stub.AbstractStub.StubFactory<PricingBlockingV2Stub>() {
        @java.lang.Override
        public PricingBlockingV2Stub newStub(io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
          return new PricingBlockingV2Stub(channel, callOptions);
        }
      };
    return PricingBlockingV2Stub.newStub(factory, channel);
  }

  /**
   * Creates a new blocking-style stub that supports unary and streaming output calls on the service
   */
  public static PricingBlockingStub newBlockingStub(
      io.grpc.Channel channel) {
    io.grpc.stub.AbstractStub.StubFactory<PricingBlockingStub> factory =
      new io.grpc.stub.AbstractStub.StubFactory<PricingBlockingStub>() {
        @java.lang.Override
        public PricingBlockingStub newStub(io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
          return new PricingBlockingStub(channel, callOptions);
        }
      };
    return PricingBlockingStub.newStub(factory, channel);
  }

  /**
   * Creates a new ListenableFuture-style stub that supports unary calls on the service
   */
  public static PricingFutureStub newFutureStub(
      io.grpc.Channel channel) {
    io.grpc.stub.AbstractStub.StubFactory<PricingFutureStub> factory =
      new io.grpc.stub.AbstractStub.StubFactory<PricingFutureStub>() {
        @java.lang.Override
        public PricingFutureStub newStub(io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
          return new PricingFutureStub(channel, callOptions);
        }
      };
    return PricingFutureStub.newStub(factory, channel);
  }

  /**
   */
  public interface AsyncService {

    /**
     */
    default void getQuote(io.sdmap.shop.api.Basket request,
        io.grpc.stub.StreamObserver<io.sdmap.shop.api.Quote> responseObserver) {
      io.grpc.stub.ServerCalls.asyncUnimplementedUnaryCall(getGetQuoteMethod(), responseObserver);
    }
  }

  /**
   * Base class for the server implementation of the service Pricing.
   */
  public static abstract class PricingImplBase
      implements io.grpc.BindableService, AsyncService {

    @java.lang.Override public final io.grpc.ServerServiceDefinition bindService() {
      return PricingGrpc.bindService(this);
    }
  }

  /**
   * A stub to allow clients to do asynchronous rpc calls to service Pricing.
   */
  public static final class PricingStub
      extends io.grpc.stub.AbstractAsyncStub<PricingStub> {
    private PricingStub(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      super(channel, callOptions);
    }

    @java.lang.Override
    protected PricingStub build(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      return new PricingStub(channel, callOptions);
    }

    /**
     */
    public void getQuote(io.sdmap.shop.api.Basket request,
        io.grpc.stub.StreamObserver<io.sdmap.shop.api.Quote> responseObserver) {
      io.grpc.stub.ClientCalls.asyncUnaryCall(
          getChannel().newCall(getGetQuoteMethod(), getCallOptions()), request, responseObserver);
    }
  }

  /**
   * A stub to allow clients to do synchronous rpc calls to service Pricing.
   */
  public static final class PricingBlockingV2Stub
      extends io.grpc.stub.AbstractBlockingStub<PricingBlockingV2Stub> {
    private PricingBlockingV2Stub(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      super(channel, callOptions);
    }

    @java.lang.Override
    protected PricingBlockingV2Stub build(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      return new PricingBlockingV2Stub(channel, callOptions);
    }

    /**
     */
    public io.sdmap.shop.api.Quote getQuote(io.sdmap.shop.api.Basket request) throws io.grpc.StatusException {
      return io.grpc.stub.ClientCalls.blockingV2UnaryCall(
          getChannel(), getGetQuoteMethod(), getCallOptions(), request);
    }
  }

  /**
   * A stub to allow clients to do limited synchronous rpc calls to service Pricing.
   */
  public static final class PricingBlockingStub
      extends io.grpc.stub.AbstractBlockingStub<PricingBlockingStub> {
    private PricingBlockingStub(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      super(channel, callOptions);
    }

    @java.lang.Override
    protected PricingBlockingStub build(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      return new PricingBlockingStub(channel, callOptions);
    }

    /**
     */
    public io.sdmap.shop.api.Quote getQuote(io.sdmap.shop.api.Basket request) {
      return io.grpc.stub.ClientCalls.blockingUnaryCall(
          getChannel(), getGetQuoteMethod(), getCallOptions(), request);
    }
  }

  /**
   * A stub to allow clients to do ListenableFuture-style rpc calls to service Pricing.
   */
  public static final class PricingFutureStub
      extends io.grpc.stub.AbstractFutureStub<PricingFutureStub> {
    private PricingFutureStub(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      super(channel, callOptions);
    }

    @java.lang.Override
    protected PricingFutureStub build(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      return new PricingFutureStub(channel, callOptions);
    }

    /**
     */
    public com.google.common.util.concurrent.ListenableFuture<io.sdmap.shop.api.Quote> getQuote(
        io.sdmap.shop.api.Basket request) {
      return io.grpc.stub.ClientCalls.futureUnaryCall(
          getChannel().newCall(getGetQuoteMethod(), getCallOptions()), request);
    }
  }

  private static final int METHODID_GET_QUOTE = 0;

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
        case METHODID_GET_QUOTE:
          serviceImpl.getQuote((io.sdmap.shop.api.Basket) request,
              (io.grpc.stub.StreamObserver<io.sdmap.shop.api.Quote>) responseObserver);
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
        default:
          throw new AssertionError();
      }
    }
  }

  public static final io.grpc.ServerServiceDefinition bindService(AsyncService service) {
    return io.grpc.ServerServiceDefinition.builder(getServiceDescriptor())
        .addMethod(
          getGetQuoteMethod(),
          io.grpc.stub.ServerCalls.asyncUnaryCall(
            new MethodHandlers<
              io.sdmap.shop.api.Basket,
              io.sdmap.shop.api.Quote>(
                service, METHODID_GET_QUOTE)))
        .build();
  }

  private static abstract class PricingBaseDescriptorSupplier
      implements io.grpc.protobuf.ProtoFileDescriptorSupplier, io.grpc.protobuf.ProtoServiceDescriptorSupplier {
    PricingBaseDescriptorSupplier() {}

    @java.lang.Override
    public com.google.protobuf.Descriptors.FileDescriptor getFileDescriptor() {
      return io.sdmap.shop.api.ShopProto.getDescriptor();
    }

    @java.lang.Override
    public com.google.protobuf.Descriptors.ServiceDescriptor getServiceDescriptor() {
      return getFileDescriptor().findServiceByName("Pricing");
    }
  }

  private static final class PricingFileDescriptorSupplier
      extends PricingBaseDescriptorSupplier {
    PricingFileDescriptorSupplier() {}
  }

  private static final class PricingMethodDescriptorSupplier
      extends PricingBaseDescriptorSupplier
      implements io.grpc.protobuf.ProtoMethodDescriptorSupplier {
    private final java.lang.String methodName;

    PricingMethodDescriptorSupplier(java.lang.String methodName) {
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
      synchronized (PricingGrpc.class) {
        result = serviceDescriptor;
        if (result == null) {
          serviceDescriptor = result = io.grpc.ServiceDescriptor.newBuilder(SERVICE_NAME)
              .setSchemaDescriptor(new PricingFileDescriptorSupplier())
              .addMethod(getGetQuoteMethod())
              .build();
        }
      }
    }
    return result;
  }
}
