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
public final class WarehouseGrpc {

  private WarehouseGrpc() {}

  public static final java.lang.String SERVICE_NAME = "shop.v1.Warehouse";

  // Static method descriptors that strictly reflect the proto.
  private static volatile io.grpc.MethodDescriptor<io.sdmap.shop.api.Basket,
      io.sdmap.shop.api.Reservation> getReserveMethod;

  @io.grpc.stub.annotations.RpcMethod(
      fullMethodName = SERVICE_NAME + '/' + "Reserve",
      requestType = io.sdmap.shop.api.Basket.class,
      responseType = io.sdmap.shop.api.Reservation.class,
      methodType = io.grpc.MethodDescriptor.MethodType.UNARY)
  public static io.grpc.MethodDescriptor<io.sdmap.shop.api.Basket,
      io.sdmap.shop.api.Reservation> getReserveMethod() {
    io.grpc.MethodDescriptor<io.sdmap.shop.api.Basket, io.sdmap.shop.api.Reservation> getReserveMethod;
    if ((getReserveMethod = WarehouseGrpc.getReserveMethod) == null) {
      synchronized (WarehouseGrpc.class) {
        if ((getReserveMethod = WarehouseGrpc.getReserveMethod) == null) {
          WarehouseGrpc.getReserveMethod = getReserveMethod =
              io.grpc.MethodDescriptor.<io.sdmap.shop.api.Basket, io.sdmap.shop.api.Reservation>newBuilder()
              .setType(io.grpc.MethodDescriptor.MethodType.UNARY)
              .setFullMethodName(generateFullMethodName(SERVICE_NAME, "Reserve"))
              .setSampledToLocalTracing(true)
              .setRequestMarshaller(io.grpc.protobuf.ProtoUtils.marshaller(
                  io.sdmap.shop.api.Basket.getDefaultInstance()))
              .setResponseMarshaller(io.grpc.protobuf.ProtoUtils.marshaller(
                  io.sdmap.shop.api.Reservation.getDefaultInstance()))
              .setSchemaDescriptor(new WarehouseMethodDescriptorSupplier("Reserve"))
              .build();
        }
      }
    }
    return getReserveMethod;
  }

  /**
   * Creates a new async stub that supports all call types for the service
   */
  public static WarehouseStub newStub(io.grpc.Channel channel) {
    io.grpc.stub.AbstractStub.StubFactory<WarehouseStub> factory =
      new io.grpc.stub.AbstractStub.StubFactory<WarehouseStub>() {
        @java.lang.Override
        public WarehouseStub newStub(io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
          return new WarehouseStub(channel, callOptions);
        }
      };
    return WarehouseStub.newStub(factory, channel);
  }

  /**
   * Creates a new blocking-style stub that supports all types of calls on the service
   */
  public static WarehouseBlockingV2Stub newBlockingV2Stub(
      io.grpc.Channel channel) {
    io.grpc.stub.AbstractStub.StubFactory<WarehouseBlockingV2Stub> factory =
      new io.grpc.stub.AbstractStub.StubFactory<WarehouseBlockingV2Stub>() {
        @java.lang.Override
        public WarehouseBlockingV2Stub newStub(io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
          return new WarehouseBlockingV2Stub(channel, callOptions);
        }
      };
    return WarehouseBlockingV2Stub.newStub(factory, channel);
  }

  /**
   * Creates a new blocking-style stub that supports unary and streaming output calls on the service
   */
  public static WarehouseBlockingStub newBlockingStub(
      io.grpc.Channel channel) {
    io.grpc.stub.AbstractStub.StubFactory<WarehouseBlockingStub> factory =
      new io.grpc.stub.AbstractStub.StubFactory<WarehouseBlockingStub>() {
        @java.lang.Override
        public WarehouseBlockingStub newStub(io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
          return new WarehouseBlockingStub(channel, callOptions);
        }
      };
    return WarehouseBlockingStub.newStub(factory, channel);
  }

  /**
   * Creates a new ListenableFuture-style stub that supports unary calls on the service
   */
  public static WarehouseFutureStub newFutureStub(
      io.grpc.Channel channel) {
    io.grpc.stub.AbstractStub.StubFactory<WarehouseFutureStub> factory =
      new io.grpc.stub.AbstractStub.StubFactory<WarehouseFutureStub>() {
        @java.lang.Override
        public WarehouseFutureStub newStub(io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
          return new WarehouseFutureStub(channel, callOptions);
        }
      };
    return WarehouseFutureStub.newStub(factory, channel);
  }

  /**
   */
  public interface AsyncService {

    /**
     */
    default void reserve(io.sdmap.shop.api.Basket request,
        io.grpc.stub.StreamObserver<io.sdmap.shop.api.Reservation> responseObserver) {
      io.grpc.stub.ServerCalls.asyncUnimplementedUnaryCall(getReserveMethod(), responseObserver);
    }
  }

  /**
   * Base class for the server implementation of the service Warehouse.
   */
  public static abstract class WarehouseImplBase
      implements io.grpc.BindableService, AsyncService {

    @java.lang.Override public final io.grpc.ServerServiceDefinition bindService() {
      return WarehouseGrpc.bindService(this);
    }
  }

  /**
   * A stub to allow clients to do asynchronous rpc calls to service Warehouse.
   */
  public static final class WarehouseStub
      extends io.grpc.stub.AbstractAsyncStub<WarehouseStub> {
    private WarehouseStub(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      super(channel, callOptions);
    }

    @java.lang.Override
    protected WarehouseStub build(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      return new WarehouseStub(channel, callOptions);
    }

    /**
     */
    public void reserve(io.sdmap.shop.api.Basket request,
        io.grpc.stub.StreamObserver<io.sdmap.shop.api.Reservation> responseObserver) {
      io.grpc.stub.ClientCalls.asyncUnaryCall(
          getChannel().newCall(getReserveMethod(), getCallOptions()), request, responseObserver);
    }
  }

  /**
   * A stub to allow clients to do synchronous rpc calls to service Warehouse.
   */
  public static final class WarehouseBlockingV2Stub
      extends io.grpc.stub.AbstractBlockingStub<WarehouseBlockingV2Stub> {
    private WarehouseBlockingV2Stub(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      super(channel, callOptions);
    }

    @java.lang.Override
    protected WarehouseBlockingV2Stub build(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      return new WarehouseBlockingV2Stub(channel, callOptions);
    }

    /**
     */
    public io.sdmap.shop.api.Reservation reserve(io.sdmap.shop.api.Basket request) throws io.grpc.StatusException {
      return io.grpc.stub.ClientCalls.blockingV2UnaryCall(
          getChannel(), getReserveMethod(), getCallOptions(), request);
    }
  }

  /**
   * A stub to allow clients to do limited synchronous rpc calls to service Warehouse.
   */
  public static final class WarehouseBlockingStub
      extends io.grpc.stub.AbstractBlockingStub<WarehouseBlockingStub> {
    private WarehouseBlockingStub(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      super(channel, callOptions);
    }

    @java.lang.Override
    protected WarehouseBlockingStub build(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      return new WarehouseBlockingStub(channel, callOptions);
    }

    /**
     */
    public io.sdmap.shop.api.Reservation reserve(io.sdmap.shop.api.Basket request) {
      return io.grpc.stub.ClientCalls.blockingUnaryCall(
          getChannel(), getReserveMethod(), getCallOptions(), request);
    }
  }

  /**
   * A stub to allow clients to do ListenableFuture-style rpc calls to service Warehouse.
   */
  public static final class WarehouseFutureStub
      extends io.grpc.stub.AbstractFutureStub<WarehouseFutureStub> {
    private WarehouseFutureStub(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      super(channel, callOptions);
    }

    @java.lang.Override
    protected WarehouseFutureStub build(
        io.grpc.Channel channel, io.grpc.CallOptions callOptions) {
      return new WarehouseFutureStub(channel, callOptions);
    }

    /**
     */
    public com.google.common.util.concurrent.ListenableFuture<io.sdmap.shop.api.Reservation> reserve(
        io.sdmap.shop.api.Basket request) {
      return io.grpc.stub.ClientCalls.futureUnaryCall(
          getChannel().newCall(getReserveMethod(), getCallOptions()), request);
    }
  }

  private static final int METHODID_RESERVE = 0;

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
        case METHODID_RESERVE:
          serviceImpl.reserve((io.sdmap.shop.api.Basket) request,
              (io.grpc.stub.StreamObserver<io.sdmap.shop.api.Reservation>) responseObserver);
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
          getReserveMethod(),
          io.grpc.stub.ServerCalls.asyncUnaryCall(
            new MethodHandlers<
              io.sdmap.shop.api.Basket,
              io.sdmap.shop.api.Reservation>(
                service, METHODID_RESERVE)))
        .build();
  }

  private static abstract class WarehouseBaseDescriptorSupplier
      implements io.grpc.protobuf.ProtoFileDescriptorSupplier, io.grpc.protobuf.ProtoServiceDescriptorSupplier {
    WarehouseBaseDescriptorSupplier() {}

    @java.lang.Override
    public com.google.protobuf.Descriptors.FileDescriptor getFileDescriptor() {
      return io.sdmap.shop.api.ShopProto.getDescriptor();
    }

    @java.lang.Override
    public com.google.protobuf.Descriptors.ServiceDescriptor getServiceDescriptor() {
      return getFileDescriptor().findServiceByName("Warehouse");
    }
  }

  private static final class WarehouseFileDescriptorSupplier
      extends WarehouseBaseDescriptorSupplier {
    WarehouseFileDescriptorSupplier() {}
  }

  private static final class WarehouseMethodDescriptorSupplier
      extends WarehouseBaseDescriptorSupplier
      implements io.grpc.protobuf.ProtoMethodDescriptorSupplier {
    private final java.lang.String methodName;

    WarehouseMethodDescriptorSupplier(java.lang.String methodName) {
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
      synchronized (WarehouseGrpc.class) {
        result = serviceDescriptor;
        if (result == null) {
          serviceDescriptor = result = io.grpc.ServiceDescriptor.newBuilder(SERVICE_NAME)
              .setSchemaDescriptor(new WarehouseFileDescriptorSupplier())
              .addMethod(getReserveMethod())
              .build();
        }
      }
    }
    return result;
  }
}
