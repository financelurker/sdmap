// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.grpc.stub;

import io.grpc.MethodDescriptor;
import io.grpc.ServerCallHandler;

/** Placeholder with the real names that generated code uses. */
public final class ServerCalls {
    /** A unary method. */
    public interface UnaryMethod<ReqT, RespT> {
        void invoke(ReqT request, StreamObserver<RespT> responseObserver);
    }

    /** A server streaming method. */
    public interface ServerStreamingMethod<ReqT, RespT> {
        void invoke(ReqT request, StreamObserver<RespT> responseObserver);
    }

    /** A client streaming method. */
    public interface ClientStreamingMethod<ReqT, RespT> {
        StreamObserver<ReqT> invoke(StreamObserver<RespT> responseObserver);
    }

    /** A bidi streaming method. */
    public interface BidiStreamingMethod<ReqT, RespT> {
        StreamObserver<ReqT> invoke(StreamObserver<RespT> responseObserver);
    }

    public static <ReqT, RespT> ServerCallHandler<ReqT, RespT> asyncUnaryCall(
            UnaryMethod<ReqT, RespT> method) {
        return null;
    }

    public static <ReqT, RespT> ServerCallHandler<ReqT, RespT> asyncServerStreamingCall(
            ServerStreamingMethod<ReqT, RespT> method) {
        return null;
    }

    public static <ReqT, RespT> ServerCallHandler<ReqT, RespT> asyncClientStreamingCall(
            ClientStreamingMethod<ReqT, RespT> method) {
        return null;
    }

    public static <ReqT, RespT> ServerCallHandler<ReqT, RespT> asyncBidiStreamingCall(
            BidiStreamingMethod<ReqT, RespT> method) {
        return null;
    }

    public static void asyncUnimplementedUnaryCall(
            MethodDescriptor<?, ?> methodDescriptor, StreamObserver<?> responseObserver) {}

    public static <T> StreamObserver<T> asyncUnimplementedStreamingCall(
            MethodDescriptor<?, ?> methodDescriptor, StreamObserver<?> responseObserver) {
        return null;
    }
}
