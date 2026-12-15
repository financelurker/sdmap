// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.grpc.stub;

import com.google.common.util.concurrent.ListenableFuture;
import io.grpc.CallOptions;
import io.grpc.Channel;
import io.grpc.ClientCall;
import io.grpc.MethodDescriptor;
import java.util.Iterator;

/** Placeholder with the real names that generated code uses. */
public final class ClientCalls {
    public static <ReqT, RespT> void asyncUnaryCall(
            ClientCall<ReqT, RespT> call, ReqT req, StreamObserver<RespT> responseObserver) {}

    public static <ReqT, RespT> void asyncServerStreamingCall(
            ClientCall<ReqT, RespT> call, ReqT req, StreamObserver<RespT> responseObserver) {}

    public static <ReqT, RespT> StreamObserver<ReqT> asyncClientStreamingCall(
            ClientCall<ReqT, RespT> call, StreamObserver<RespT> responseObserver) {
        return null;
    }

    public static <ReqT, RespT> StreamObserver<ReqT> asyncBidiStreamingCall(
            ClientCall<ReqT, RespT> call, StreamObserver<RespT> responseObserver) {
        return null;
    }

    public static <ReqT, RespT> RespT blockingUnaryCall(
            Channel channel, MethodDescriptor<ReqT, RespT> method, CallOptions callOptions, ReqT req) {
        return null;
    }

    public static <ReqT, RespT> RespT blockingV2UnaryCall(
            Channel channel, MethodDescriptor<ReqT, RespT> method, CallOptions callOptions, ReqT req)
            throws io.grpc.StatusException {
        return null;
    }

    public static <ReqT, RespT> Iterator<RespT> blockingServerStreamingCall(
            Channel channel, MethodDescriptor<ReqT, RespT> method, CallOptions callOptions, ReqT req) {
        return null;
    }

    public static <ReqT, RespT> BlockingClientCall<?, RespT> blockingV2ServerStreamingCall(
            Channel channel, MethodDescriptor<ReqT, RespT> method, CallOptions callOptions, ReqT req) {
        return null;
    }

    public static <ReqT, RespT> BlockingClientCall<ReqT, RespT> blockingClientStreamingCall(
            Channel channel, MethodDescriptor<ReqT, RespT> method, CallOptions callOptions) {
        return null;
    }

    public static <ReqT, RespT> BlockingClientCall<ReqT, RespT> blockingBidiStreamingCall(
            Channel channel, MethodDescriptor<ReqT, RespT> method, CallOptions callOptions) {
        return null;
    }

    public static <ReqT, RespT> ListenableFuture<RespT> futureUnaryCall(
            ClientCall<ReqT, RespT> call, ReqT req) {
        return null;
    }
}
