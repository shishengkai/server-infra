#!/bin/bash

# Make sure to run as root
# 确保以 root 权限运行
if [[ $EUID -ne 0 ]]; then
   echo "This script must be run as root. Please use sudo."
   echo "此脚本必须以 root 权限运行，请使用 sudo。"
   exit 1
fi

# 1. Enable kernel IP forwarding and make it persistent
# 1. 开启内核转发并持久化
sysctl -w net.ipv4.ip_forward=1

cat >/etc/sysctl.d/99-snat.conf <<EOF
net.ipv4.ip_forward = 1
net.ipv4.conf.all.rp_filter = 0
net.ipv4.conf.default.rp_filter = 0
EOF

sysctl -p /etc/sysctl.d/99-snat.conf

# 2. Ensure persistent tools are installed (for Ubuntu/Debian)
# 2. 确保安装持久化工具 (针对 Ubuntu/Debian)
if command -v apt-get >/dev/null 2>&1; then
  if ! dpkg -s iptables-persistent >/dev/null 2>&1; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y iptables-persistent
  fi
fi

# 3. Clear old rules (Filter, NAT, Mangle)
# 3. 清理旧规则（Filter, NAT, Mangle）
iptables -F
iptables -t nat -F
iptables -t mangle -F

# 4. Set FORWARD chain policy to drop by default
# 4. 【进阶安全微调】设置 FORWARD 链策略
# Default: deny all forwarded packets
# 默认拒绝所有转发包
iptables -P FORWARD DROP

# 5. Allow outbound traffic from internal network (192.168.0.0/16)
# 5. 允许来自内网网段 (192.168.0.0/16) 的流出请求
iptables -A FORWARD -s 192.168.0.0/16 -j ACCEPT

# 6. Allow established or related return traffic (essential to ensure responses can come back)
# 6. 允许已建立的或相关的回程流量 (关键：保证请求能回来)
iptables -A FORWARD -m state --state ESTABLISHED,RELATED -j ACCEPT

# 7. Set SNAT (Source Address Translation)
# 7. 设置 SNAT (源地址伪装)
# Explicitly specify the outbound network interface (usually eth0, verify with ip route)
# 显式指定出口网卡（通常为 eth0，根据 ip route 确认）
iptables -t nat -A POSTROUTING -o eth0 -j MASQUERADE

# 8. Optimize packet fragmentation (fix issues with dropped large packets / HTTPS stalls)
# 8. 优化分片 (解决大包丢包/HTTPS 卡顿)
iptables -t mangle -A FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu

# 9. Persist rules using iptables-persistent
# 9. 持久化保存规则
# Use the standard path for iptables-persistent
# 使用 iptables-persistent 的标准路径
if [ -d /etc/iptables ]; then
  iptables-save > /etc/iptables/rules.v4
  echo "Rules saved to /etc/iptables/rules.v4"
  echo "规则已保存至 /etc/iptables/rules.v4"
fi

# 10. Done!
# 10. 完成！
echo "SNAT advanced security configuration complete!"
echo "SNAT 安全进阶配置完成！"


# 最后的“临门一脚”
# 脚本跑完后，请务必去阿里云控制台完成那两个手动操作，否则流量进不来也出不去：

# 关闭源/目的检查：在 ECS 的“网卡”设置里，找到这台中转机，把“源/目的检查”关掉。这是云环境的安全限制，不关掉的话，它会丢弃所有不是发给它自己的包。

# 配置 VPC 路由表：去 VPC 路由表里添加 0.0.0.0/0，下一跳指向这台 ECS。
    # 这是自建方案最容易被忽略的一步。你虽然配好了中转机，但内网机并不知道“上网要找中转机”。
    # 进入阿里云 VPC 控制台 -> 路由表。
    # 找到你内网机所在的路由表，添加一条 自定义路由条目：
    # 目标网段：0.0.0.0/0（代表所有公网流量）
    # 下一跳类型：ECS 实例
    # 下一跳实例：选择你的那台 中转机（有公网 IP 的那台）。

# 操作完后，你可以尝试在同一 VPC 的内网机上执行 ping 8.8.8.8 看看通不通。