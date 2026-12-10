FROM docker.io/tozd/dinit:alpine-322

EXPOSE 25/tcp 465/tcp 587/tcp

VOLUME /var/log/postfix
VOLUME /var/spool/postfix
VOLUME /etc/sasl2

ENV MAILNAME=mail.example.com
ENV MY_NETWORKS="172.17.0.0/16 127.0.0.0/8"
ENV MY_DESTINATION="localhost.localdomain, localhost"
ENV ROOT_ALIAS="admin@example.com"
ENV LOG_TO_STDOUT=0
ENV DINIT_JSON_STDOUT=0

COPY ./libs /tmp/libs

# The queue lives on persistent volumes, owned by the ids the first images
# gave Postfix: postfix 100:101, postdrop 102, vmail 101. The postfix package
# takes the next free system ids, so create its users first: a base image
# that adds its own system user (the alpine-322 tag gained klogd at 100:101)
# would otherwise shift them, and Postfix could no longer open its queue.
# Nothing in this image runs klogd. The build fails if the ids still differ.
RUN if getent passwd klogd >/dev/null; then deluser klogd; fi && \
  if getent group klogd >/dev/null; then delgroup klogd; fi && \
  addgroup -S -g 101 postfix && \
  adduser -S -D -H -u 100 -G postfix -h /var/spool/postfix -s /sbin/nologin -g postfix postfix && \
  addgroup -S -g 102 postdrop && \
  adduser -S -D -H -u 101 -G postdrop -h /var/mail/domains -s /sbin/nologin -g vmail vmail && \
  apk add --no-cache postfix postfix-pgsql postfix-pcre cyrus-sasl && \
  test "$(id -u postfix):$(id -g postfix):$(getent group postdrop | cut -d: -f3)" = "100:101:102"

RUN postconf -e mydestination="localhost.localdomain, localhost" && \
  postconf -e smtpd_banner='$myhostname ESMTP $mail_name' && \
  postconf -# myhostname && \
  postconf -e inet_protocols=ipv4 && \
  postconf -e "smtpd_sasl_auth_enable = yes" && \
  postconf -e "smtpd_sasl_path = smtpd" && \
  postconf -e "cyrus_sasl_config_path = /etc/postfix/sasl" && \
  mkdir /etc/postfix/sasl && \
  mkdir /var/spool/filter && \
  chown nobody /var/spool/filter && \
  apk add --allow-untrusted /tmp/libs/$(uname -m)/cyrus-sasl-sql-2.1.28-r9.apk && \
  rm -rf /tmp/libs


ENV POSTFIX_PATH="/usr/libexec/postfix/master"

COPY ./etc/postfix/sasl/smtpd.conf /etc/postfix/sasl
COPY ./etc/postfix/aliases /etc/postfix/aliases
COPY ./etc/service/postfix /etc/service/postfix
COPY ./etc/service/saslauthd /etc/service/saslauthd
COPY ./etc/service/logger /etc/service/logger
COPY ./usr/local/bin /usr/local/bin
COPY ./usr/libexec/postfix/postfix-script /usr/libexec/postfix/postfix-script
