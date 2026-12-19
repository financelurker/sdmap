// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.shop.api;

/** Stands in for the outer class protoc generates: the file descriptor only. */
public final class ShopProto {
    private ShopProto() {}

    public static com.google.protobuf.Descriptors.FileDescriptor getDescriptor() {
        return descriptor;
    }

    private static com.google.protobuf.Descriptors.FileDescriptor descriptor;

    static {
        java.lang.String[] descriptorData = {
        "\n\nshop.proto\022\007shop.v1\")\n\006Basket\022\020\n\010custo" +
        "mer\030\001 \001(\t\022\r\n\005items\030\002 \003(\t\"\034\n\005Quote\022\023\n\013tot" +
        "al_cents\030\001 \001(\003\"\031\n\013Reservation\022\n\n\002id\030\001 \001(" +
        "\t26\n\007Pricing\022+\n\010GetQuote\022\017.shop.v1.Baske" +
        "t\032\016.shop.v1.Quote2=\n\tWarehouse\0220\n\007Reserv" +
        "e\022\017.shop.v1.Basket\032\024.shop.v1.Reservation" +
        "B\037\n\020org.sdm.shop.apiB\tShopProtoP\001b\006proto" +
        "3"
        };
        descriptor = com.google.protobuf.Descriptors.FileDescriptor.internalBuildGeneratedFileFrom(
                descriptorData, new com.google.protobuf.Descriptors.FileDescriptor[] {});
    }
}
