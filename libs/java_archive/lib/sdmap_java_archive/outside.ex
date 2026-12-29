# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Outside do
  @moduledoc """
  What a call of code outside the source may do, by the key of its method.

  A library that SDMap does not read may do anything. A call of one counts
  as unknown (`unknown?/1`) unless

    * the library works on values in memory (texts, collections, JSON, XML)
      or only logs;
    * an analyzer reads the technology, so that what it does not find is a
      matter of that analyzer;
    * the call itself shows that it does nothing outside the program: it
      creates or closes an object, reads or sets a property, or builds up a
      value.

  Of the JDK, it is the other way round: only the calls that are known to
  leave the program count, such as those of sockets, URLs and processes.
  """

  # What works on values in memory, and logging.
  @quiet_packages ~w(java.lang. java.util. java.time. java.math. java.text. java.nio. java.io.
                     java.security. java.beans. java.awt. javax.swing. javax.management.ObjectName
                     org.slf4j. org.apache.logging. org.apache.log4j. org.apache.commons.logging.
                     org.apache.juli. org.jboss.logging. org.apache.commons.lang
                     com.google.common.base. com.google.common.collect.
                     com.google.protobuf. org.springframework.util.
                     org.springframework.core.style. kotlin.)

  # More of it, whose texts and comparisons `SdmapJavaArchive.Implied` still follows.
  @in_memory ~w(com.fasterxml. com.google.api.client.util. com.google.gson. freemarker.template.
                jakarta.mail.internet. javax.mail.internet. org.apache.commons.codec.
                org.apache.commons.collections org.apache.commons.digester
                org.apache.commons.io.FilenameUtils org.apache.commons.validator.
                org.apache.http.impl.client.HttpClients# org.apache.http.util.
                org.apache.lucene.document. org.json. org.jsoup.
                org.kie.internal.io.ResourceFactory# org.locationtech.jts.geom.)

  # The technologies that analyzers read.
  @read ~w(com.querydsl. io.grpc. org.apache.kafka. org.aspectj. org.hibernate. org.neo4j.
           org.reactivestreams. org.springframework.amqp. org.springframework.aot.
           org.springframework.beans. org.springframework.boot. org.springframework.context.
           org.springframework.core. org.springframework.data. org.springframework.expression.
           org.springframework.http. org.springframework.jdbc. org.springframework.jms.
           org.springframework.kafka. org.springframework.messaging. org.springframework.orm.
           org.springframework.security. org.springframework.transaction. org.springframework.ui.
           org.springframework.web. picocli. reactor.) ++
          for(
            root <- ~w(javax. jakarta.),
            api <- ~w(annotation. inject. jms. persistence. servlet. transaction. validation. ws.),
            do: root <> api
          )

  @jdk ~w(java. jdk. sun. com.sun.jdi. com.sun.management. com.sun.net. com.sun.source.
          com.sun.tools. org.ietf. org.w3c. org.xml.) ++
         for(
           api <- ~w(accessibility. crypto. imageio. lang.model. management. naming. net. print.
                     rmi. script. security. sound. sql. swing. tools. xml.),
           do: "javax." <> api
         )
  @jdk_outside ~r{^java\.(
      lang\.(ProcessBuilder\#start|Runtime\#exec)
      |net\.(URL\#(openConnection|openStream|getContent)|(Http)?URLConnection\#(connect|getInputStream|getOutputStream|getResponseCode|getContent))
      |net\.(ServerSocket\#accept|DatagramSocket\#(send|receive)|Socket\#(connect|getInputStream|getOutputStream))
      |net\.http\.(HttpClient\#send|WebSocket\$Builder\#buildAsync)
      |nio\.channels\.\w*(Socket|Datagram)Channel\#(connect|accept|read|write|send|receive)
      |rmi\.(Naming|registry\.Registry)\#
    )\w*\(
    |^javax\.naming\.(directory\.)?(Initial)?(Dir)?Context\#(lookup|search|bind|rebind|unbind)\w*\(
    |^javax\.imageio\.ImageIO\#(read\(Ljava/(io/File|net/URL);|write\(.*Ljava/io/File;)}x

  @exception ~r/(Exception|Error)#/
  # Copies between streams that the caller opened.
  @copies ~r{^org\.apache\.commons\.io\.IOUtils#(?!.*Ljava/net/UR)}
  @call ~r/^([^#]+)#([^(]*)\((.*)\)(.*)$/
  @parameter ~r/\[*(?:L[^;]*;|[ZBCSIJFD])/

  @doc "The beginnings of the names of code that works on values in memory or logs."
  @spec quiet_packages() :: [String.t()]
  def quiet_packages, do: @quiet_packages

  @doc """
  Whether nothing is known about what a call of this method, which is not in
  the source, does outside the program.

      iex> SdmapJavaArchive.Outside.unknown?("com.amazonaws.services.s3.AmazonS3#deleteObject(Ljava/lang/String;Ljava/lang/String;)V")
      true
      iex> SdmapJavaArchive.Outside.unknown?("com.amazonaws.services.s3.model.S3Object#getKey()Ljava/lang/String;")
      false
      iex> SdmapJavaArchive.Outside.unknown?("java.net.URL#openConnection()Ljava/net/URLConnection;")
      true
      iex> SdmapJavaArchive.Outside.unknown?("java.lang.String#trim()Ljava/lang/String;")
      false
      iex> SdmapJavaArchive.Outside.unknown?("javax.mail.Transport#send(Ljavax/mail/Message;)V")
      true
  """
  @spec unknown?(String.t()) :: boolean()
  def unknown?(key) do
    cond do
      String.starts_with?(key, @read ++ @in_memory) -> false
      String.starts_with?(key, @jdk) -> key =~ @jdk_outside
      String.starts_with?(key, ["[" | @quiet_packages]) -> false
      key =~ @exception or key =~ @copies -> false
      true -> not harmless?(Regex.run(@call, key))
    end
  end

  # Whether the name and the types of a call show that it only works on an object.
  defp harmless?([_, class, name, parameters, returns]) do
    own = "L" <> String.replace(class, ".", "/") <> ";"

    name in ~w(<init> close releaseConnection) or returns == own or
      String.contains?(class <> returns, "Builder") or
      (parameters == "" and
         name =~
           ~r/^((get|is|has|to|as)[A-Z]|(name|value|size|iterator|hashCode|next|length|isEmpty)$)/) or
      (returns == "V" and name =~ ~r/^(set|with|add)[A-Z]/ and
         length(Regex.scan(@parameter, parameters)) == 1)
  end

  defp harmless?(nil), do: true
end
